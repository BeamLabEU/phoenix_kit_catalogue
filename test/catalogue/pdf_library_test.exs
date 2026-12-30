defmodule PhoenixKitCatalogue.Catalogue.PdfLibraryTest do
  @moduledoc """
  Integration tests for the PDF library context.

  Pure-function pieces (item_titles, sha256_file) are deferred to a
  later split since they don't introduce new test infra. This file
  focuses on DB-touching functions: list/get/count, trash/restore/
  permanent-delete, worker callbacks, search, and `prune_orphan_page_contents`.

  Upload tests use core Storage with a temporary local bucket. The SQL
  sandbox rolls back database changes, but cannot undo filesystem writes.
  """
  use PhoenixKitCatalogue.DataCase, async: false

  import ExUnit.CaptureLog

  alias Ecto.Adapters.SQL
  alias Ecto.Adapters.SQL.Sandbox
  alias PhoenixKit.Modules.Storage
  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Catalogue.PdfLibrary
  alias PhoenixKitCatalogue.Schemas.{Pdf, PdfExtraction, PdfPage, PdfPageContent}
  alias PhoenixKitCatalogue.Test.MediaHooks

  defp now_truncated, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp insert_file!(opts \\ []) do
    # Insert a minimal `phoenix_kit_files` row directly via SQL so we
    # can pin a Pdf row to it without going through Storage.store_file
    # (which writes to disk + bucket-manages). Mirrors what core's
    # Storage would persist for a small PDF.
    file_uuid = Keyword.get(opts, :uuid, UUIDv7.generate())
    user_uuid = Keyword.get(opts, :user_uuid, ensure_user_uuid())

    checksum =
      Keyword.get(
        opts,
        :file_checksum,
        :crypto.strong_rand_bytes(32) |> Base.encode16(case: :lower)
      )

    SQL.query!(
      Repo,
      """
      INSERT INTO phoenix_kit_files
        (uuid, original_file_name, file_name, file_path, mime_type, file_type,
         ext, file_checksum, user_file_checksum, size, status, user_uuid,
         inserted_at, updated_at)
      VALUES ($1, 'sample.pdf', 'sample.pdf', '/tmp/sample.pdf',
              'application/pdf', 'document', 'pdf', $2, $3, 1024, 'active',
              $4, NOW(), NOW())
      """,
      [
        Ecto.UUID.dump!(file_uuid),
        checksum,
        :crypto.hash(:sha256, "#{user_uuid}#{checksum}") |> Base.encode16(case: :lower),
        Ecto.UUID.dump!(user_uuid)
      ]
    )

    file_uuid
  end

  defp ensure_user_uuid(
         fixed_uuid \\ "019dffff-ffff-7fff-bfff-ffffffffffff",
         email \\ "pdf-library-test@example.com"
       ) do
    # Insert a minimal user via raw SQL so we don't trip
    # `register_user`'s rate-limiter (Hammer ETS isn't started in this
    # test env, see error trace at `RateLimiter.check_rate_limit/3`).
    # Reuses a single fixed UUID across the test file so duplicate
    # inserts no-op via ON CONFLICT.

    SQL.query!(
      Repo,
      """
      INSERT INTO phoenix_kit_users
        (uuid, email, hashed_password, account_type, is_active, inserted_at, updated_at)
      VALUES ($1, $2, $3, 'person', true, NOW(), NOW())
      ON CONFLICT (uuid) DO NOTHING
      """,
      [
        Ecto.UUID.dump!(fixed_uuid),
        email,
        # Bcrypt hash placeholder — never validated since tests never log in.
        "$2b$12$0000000000000000000000000000000000000000000000000000."
      ]
    )

    fixed_uuid
  end

  defp insert_pdf!(file_uuid, attrs \\ %{}) do
    {:ok, pdf} =
      %Pdf{}
      |> Pdf.changeset(
        Map.merge(
          %{
            file_uuid: file_uuid,
            original_filename: "test-#{System.unique_integer([:positive])}.pdf",
            byte_size: 1024
          },
          attrs
        )
      )
      |> Repo.insert()

    pdf
  end

  defp insert_extraction!(file_uuid, attrs \\ %{}) do
    {:ok, ext} =
      %PdfExtraction{}
      |> PdfExtraction.changeset(Map.merge(%{file_uuid: file_uuid}, attrs))
      |> Repo.insert()

    ext
  end

  # ── list / count / get ─────────────────────────────────────────────

  describe "list_pdfs/1" do
    test "active filter excludes trashed rows by default" do
      file = insert_file!()
      _active = insert_pdf!(file)
      _trashed = insert_pdf!(file, %{status: "trashed", trashed_at: now_truncated()})

      assert [%Pdf{status: "active"}] = Catalogue.list_pdfs()
    end

    test "trashed filter shows only trashed rows" do
      file = insert_file!()
      _active = insert_pdf!(file)
      _trashed = insert_pdf!(file, %{status: "trashed", trashed_at: now_truncated()})

      assert [%Pdf{status: "trashed"}] = Catalogue.list_pdfs(status: "trashed")
    end

    test "nil status returns both active and trashed" do
      file = insert_file!()
      _active = insert_pdf!(file)
      _trashed = insert_pdf!(file, %{status: "trashed", trashed_at: now_truncated()})

      assert length(Catalogue.list_pdfs(status: nil)) == 2
    end

    test "preloads :extraction" do
      file = insert_file!()
      pdf = insert_pdf!(file)
      _ext = insert_extraction!(file, %{extraction_status: "extracted", page_count: 5})

      [loaded] = Catalogue.list_pdfs()
      assert loaded.uuid == pdf.uuid
      assert %PdfExtraction{extraction_status: "extracted", page_count: 5} = loaded.extraction
    end
  end

  describe "list_pdfs/1 + count_pdfs/1 — filename search in the query" do
    test "the search narrows the list and the count, case-insensitively" do
      file = insert_file!()
      kitchen = insert_pdf!(file, %{original_filename: "Kitchen-2026.pdf"})
      _bath = insert_pdf!(file, %{original_filename: "bath.pdf"})

      assert [%Pdf{uuid: uuid}] = Catalogue.list_pdfs(search: "kitch")
      assert uuid == kitchen.uuid
      assert Catalogue.count_pdfs(search: " KITCH ") == 1
      assert Catalogue.count_pdfs(search: "") == 2
    end

    test "% and _ in the search are literal" do
      file = insert_file!()
      _plain = insert_pdf!(file, %{original_filename: "price list.pdf"})
      pct = insert_pdf!(file, %{original_filename: "price_50%.pdf"})

      assert [%Pdf{uuid: uuid}] = Catalogue.list_pdfs(search: "_50%")
      assert uuid == pct.uuid
    end

    test "a NUL byte in the search is dropped, not sent to Postgres" do
      file = insert_file!()
      pdf = insert_pdf!(file, %{original_filename: "kitchen.pdf"})

      assert [%Pdf{uuid: uuid}] = Catalogue.list_pdfs(search: "kit\0chen")
      assert uuid == pdf.uuid
      assert Catalogue.count_pdfs(search: "\0") == 1
    end

    test "the search reaches past the first page" do
      file = insert_file!()
      old = insert_pdf!(file, %{original_filename: "the-oldest.pdf"})

      Repo.update_all(from(p in Pdf, where: p.uuid == ^old.uuid),
        set: [inserted_at: ~U[2020-01-01 00:00:00Z]]
      )

      for _ <- 1..3, do: insert_pdf!(file)

      refute Enum.any?(Catalogue.list_pdfs(limit: 3), &(&1.uuid == old.uuid))
      assert [%Pdf{}] = Catalogue.list_pdfs(limit: 3, search: "oldest")
    end

    test "pages neither skip nor repeat rows inserted in the same second" do
      file = insert_file!()
      for _ <- 1..5, do: insert_pdf!(file)

      Repo.update_all(Pdf, set: [inserted_at: ~U[2026-01-01 00:00:00Z]])

      paged =
        Enum.flat_map(0..4, fn offset -> Catalogue.list_pdfs(limit: 1, offset: offset) end)

      assert length(Enum.uniq_by(paged, & &1.uuid)) == 5
    end
  end

  describe "count_pdfs/1" do
    test "counts active by default" do
      file = insert_file!()
      _ = insert_pdf!(file)
      _ = insert_pdf!(file, %{status: "trashed", trashed_at: now_truncated()})

      assert Catalogue.count_pdfs() == 1
    end

    test "counts all when status: nil" do
      file = insert_file!()
      _ = insert_pdf!(file)
      _ = insert_pdf!(file, %{status: "trashed", trashed_at: now_truncated()})

      assert Catalogue.count_pdfs(status: nil) == 2
    end
  end

  describe "the file lock shared by upload and permanent delete" do
    # A permanent delete counts the file's entries and may trash it; an
    # upload of the same bytes writes its entry under the same advisory
    # lock, so neither can land in the middle of the other. Here another
    # connection holds the lock: the delete waits for it.
    test "permanently_delete_pdf/2 waits for the file's lock" do
      file = insert_file!()
      pdf = insert_pdf!(file)
      test_pid = self()

      holder =
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo)

          Repo.transaction(fn ->
            Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
              PdfLibrary.file_lock_key(file)
            ])

            send(test_pid, :locked)

            receive do
              :release -> :ok
            end
          end)
        end)

      assert_receive :locked, 5_000
      deleter = Task.async(fn -> PdfLibrary.permanently_delete_pdf(pdf) end)

      assert Task.yield(deleter, 300) == nil, "the delete did not wait for the lock"

      send(holder.pid, :release)
      Task.await(holder)
      assert {:ok, _} = Task.await(deleter, 5_000)
      assert Catalogue.get_pdf(pdf.uuid) == nil
    end
  end

  describe "get_pdf/1" do
    test "returns the row by uuid" do
      file = insert_file!()
      pdf = insert_pdf!(file)

      loaded = Catalogue.get_pdf(pdf.uuid)
      assert %Pdf{} = loaded
      assert loaded.uuid == pdf.uuid
    end

    test "returns nil for unknown uuid" do
      assert Catalogue.get_pdf(UUIDv7.generate()) == nil
    end
  end

  # ── trash / restore / permanently_delete ───────────────────────────

  describe "trash_pdf/2" do
    test "flips status to trashed + stamps trashed_at" do
      file = insert_file!()
      pdf = insert_pdf!(file)

      {:ok, trashed} = Catalogue.trash_pdf(pdf, actor_uuid: ensure_user_uuid())

      assert trashed.status == "trashed"
      assert %DateTime{} = trashed.trashed_at
    end
  end

  describe "restore_pdf/2" do
    test "flips status to active + clears trashed_at" do
      file = insert_file!()
      pdf = insert_pdf!(file, %{status: "trashed", trashed_at: now_truncated()})

      {:ok, restored} = Catalogue.restore_pdf(pdf, actor_uuid: ensure_user_uuid())

      assert restored.status == "active"
      assert restored.trashed_at == nil
    end
  end

  describe "permanently_delete_pdf/2" do
    test "deletes the row" do
      file = insert_file!()
      pdf = insert_pdf!(file)

      {:ok, _} = Catalogue.permanently_delete_pdf(pdf, actor_uuid: ensure_user_uuid())

      assert Catalogue.get_pdf(pdf.uuid) == nil
    end

    test "a second delete of the same entry is an error, not a raise" do
      pdf = insert_pdf!(insert_file!())

      assert {:ok, _} = Catalogue.permanently_delete_pdf(pdf)
      assert {:error, %Ecto.Changeset{}} = Catalogue.permanently_delete_pdf(pdf)
    end

    test "leaves underlying file alone if other Pdf rows reference it" do
      file = insert_file!()
      pdf_a = insert_pdf!(file)
      _pdf_b = insert_pdf!(file)

      {:ok, _} = Catalogue.permanently_delete_pdf(pdf_a, actor_uuid: ensure_user_uuid())

      # File row is still present; cascading delete didn't fire.
      assert Repo.get(PhoenixKit.Modules.Storage.File, file) != nil
    end

    test "hands a root-level file to the trash when the last row goes" do
      file = insert_file!()
      pdf = insert_pdf!(file)

      {:ok, _} = Catalogue.permanently_delete_pdf(pdf, actor_uuid: ensure_user_uuid())

      assert %{status: "trashed"} = Repo.get(PhoenixKit.Modules.Storage.File, file)
    end

    test "leaves a file that is a product's attachment alone (content de-dup shares the row)" do
      # Storage de-duplicates by content store-wide: a library PDF can point
      # at the very file attached to a product. Deleting the library entry
      # must not trash the product's document (review sweep, 2026-09-12).
      file = insert_file!()
      catalogue = PhoenixKitCatalogue.LiveCase.fixture_catalogue(%{name: "Docs Cat"})

      item =
        PhoenixKitCatalogue.LiveCase.fixture_item(%{
          name: "Board",
          catalogue_uuid: catalogue.uuid
        })

      {:ok, _} = PhoenixKitCatalogue.Attachments.attach_files(item, [file], featured: nil)
      pdf = insert_pdf!(file)

      {:ok, _} = Catalogue.permanently_delete_pdf(pdf, actor_uuid: ensure_user_uuid())

      assert %{status: "active", folder_uuid: folder} =
               Repo.get(PhoenixKit.Modules.Storage.File, file)

      assert is_binary(folder)
    end
  end

  # ── worker callbacks ───────────────────────────────────────────────

  describe "PdfLibrary.mark_extracting/1 and friends" do
    test "mark_extracting flips status from pending to extracting" do
      file = insert_file!()
      _ = insert_pdf!(file)
      _ = insert_extraction!(file)

      {:ok, %PdfExtraction{extraction_status: "extracting"}} =
        PdfLibrary.mark_extracting(file)
    end

    test "mark_extracted records page_count + extracted_at" do
      file = insert_file!()
      _ = insert_pdf!(file)
      _ = insert_extraction!(file, %{extraction_status: "extracting"})

      {:ok, ext} = PdfLibrary.mark_extracted(file, 100)
      assert ext.extraction_status == "extracted"
      assert ext.page_count == 100
      assert %DateTime{} = ext.extracted_at
    end

    test "mark_failed truncates the message to 500 chars" do
      file = insert_file!()
      _ = insert_pdf!(file)
      _ = insert_extraction!(file, %{extraction_status: "extracting"})

      long = String.duplicate("X", 1000)
      {:ok, ext} = PdfLibrary.mark_failed(file, long)

      assert byte_size(ext.error_message) == 500
      assert ext.extraction_status == "failed"
    end

    test "returns :not_found when extraction row doesn't exist" do
      assert {:error, :not_found} = PdfLibrary.mark_extracting(UUIDv7.generate())
    end
  end

  describe "PdfLibrary.search_pdf_contents/2" do
    test "finds pages by free text, grouped per PDF with page + snippet" do
      file = insert_file!()
      pdf = insert_pdf!(file, %{original_filename: "manual.pdf"})
      {:ok, _} = PdfLibrary.insert_page(file, 1, "installation guide for the X-200 bracket")
      {:ok, _} = PdfLibrary.insert_page(file, 2, "unrelated appendix text")

      assert [%{pdf: found, total_matches: 1, hits: [hit]}] =
               PdfLibrary.search_pdf_contents("X-200")

      assert found.uuid == pdf.uuid
      assert hit.page_number == 1
      assert hit.snippet =~ "X-200"
    end

    test "trashed PDFs are excluded and short queries return nothing" do
      file = insert_file!()
      pdf = insert_pdf!(file)
      {:ok, _} = PdfLibrary.insert_page(file, 1, "searchable body")
      {:ok, _} = PdfLibrary.trash_pdf(pdf)

      assert PdfLibrary.search_pdf_contents("searchable") == []
      assert PdfLibrary.search_pdf_contents("s") == []
      # Both the literal search and the trigram fallback send the text to
      # Postgres, which refuses a NUL byte.
      assert PdfLibrary.search_pdf_contents("zz\0zz") == []
      assert PdfLibrary.search_pdf_contents("") == []
    end
  end

  describe "PdfLibrary.more_pdf_content_matches/3" do
    test "pages beyond the preview batch load with offset" do
      file = insert_file!()
      pdf = insert_pdf!(file)

      for n <- 1..7 do
        {:ok, _} = PdfLibrary.insert_page(file, n, "widget spec sheet page #{n}")
      end

      [%{pdf: found, total_matches: 7, hits: preview}] =
        PdfLibrary.search_pdf_contents("widget", per_pdf: 5)

      assert found.uuid == pdf.uuid
      assert length(preview) == 5

      more = PdfLibrary.more_pdf_content_matches("widget", pdf.uuid, offset: 5, limit: 50)
      assert Enum.map(more, & &1.page_number) == [6, 7]

      assert PdfLibrary.more_pdf_content_matches("w", pdf.uuid, offset: 0) == []
    end
  end

  describe "PdfLibrary.insert_page/3" do
    test "inserts a page row + content row on first call" do
      file = insert_file!()
      _ = insert_pdf!(file)

      {:ok, %PdfPage{}} = PdfLibrary.insert_page(file, 1, "hello world")

      assert Repo.aggregate(PdfPage, :count, :file_uuid) == 1
      assert Repo.aggregate(PdfPageContent, :count, :content_hash) == 1
    end

    test "deduplicates the content row across two pages with identical text" do
      file = insert_file!()
      _ = insert_pdf!(file)

      {:ok, _} = PdfLibrary.insert_page(file, 1, "shared text")
      {:ok, _} = PdfLibrary.insert_page(file, 2, "shared text")

      assert Repo.aggregate(PdfPage, :count, :file_uuid) == 2
      assert Repo.aggregate(PdfPageContent, :count, :content_hash) == 1
    end

    test "is idempotent on re-insert (on_conflict: :nothing on PdfPage PK)" do
      file = insert_file!()
      _ = insert_pdf!(file)

      {:ok, _} = PdfLibrary.insert_page(file, 1, "x")
      # Re-running is a no-op on the PK conflict
      _ = PdfLibrary.insert_page(file, 1, "x")

      assert Repo.aggregate(PdfPage, :count, :file_uuid) == 1
    end
  end

  # ── prune_orphan_page_contents ─────────────────────────────────────

  describe "PdfLibrary.prune_orphan_page_contents/0" do
    test "removes content rows with no referencing pdf_pages" do
      two_hours_ago = DateTime.add(now_truncated(), -7200, :second)

      Repo.insert_all(PdfPageContent, [
        %{content_hash: String.duplicate("a", 64), text: "orphan", inserted_at: two_hours_ago}
      ])

      assert Catalogue.prune_orphan_pdf_page_contents() == 1
      assert Repo.aggregate(PdfPageContent, :count, :content_hash) == 0
    end

    # `insert_page/3` writes the content row, then the page row: a fresh
    # unreferenced row may be an extraction between the two.
    test "keeps a fresh unreferenced content row" do
      Repo.insert_all(PdfPageContent, [
        %{
          content_hash: String.duplicate("b", 64),
          text: "in flight",
          inserted_at: now_truncated()
        }
      ])

      assert Catalogue.prune_orphan_pdf_page_contents() == 0
      assert Repo.aggregate(PdfPageContent, :count, :content_hash) == 1
    end

    test "a page whose content row is gone is an error tuple, not a raise" do
      file = insert_file!()
      _ = insert_pdf!(file)

      assert {:error, %Ecto.Changeset{} = changeset} =
               %PdfPage{}
               |> PdfPage.changeset(%{
                 file_uuid: file,
                 page_number: 1,
                 content_hash: String.duplicate("c", 64),
                 inserted_at: now_truncated()
               })
               |> Repo.insert()

      assert %{content_hash: [_]} = errors_on(changeset)
    end

    test "keeps content rows that any pdf_pages row references" do
      file = insert_file!()
      _ = insert_pdf!(file)
      {:ok, _} = PdfLibrary.insert_page(file, 1, "kept")

      assert Catalogue.prune_orphan_pdf_page_contents() == 0
      assert Repo.aggregate(PdfPageContent, :count, :content_hash) == 1
    end
  end

  # ── search ─────────────────────────────────────────────────────────

  describe "search_pdfs_for_item/2" do
    setup do
      file = insert_file!()
      pdf = insert_pdf!(file, %{original_filename: "kitchen-catalogue.pdf"})
      _ = insert_extraction!(file, %{extraction_status: "extracted", page_count: 3})

      {:ok, _} = PdfLibrary.insert_page(file, 1, "Wooden cabinet hinge with damper")
      {:ok, _} = PdfLibrary.insert_page(file, 2, "Stainless steel sink 60cm")
      {:ok, _} = PdfLibrary.insert_page(file, 3, "Drawer slide 450mm full extension")

      item =
        Repo.insert!(%PhoenixKitCatalogue.Schemas.Item{
          name: "hinge",
          catalogue_uuid: nil,
          status: "active",
          unit: "piece"
        })

      # NB: don't expose `file:` — `:file` is a reserved ExUnit context
      # key (test-metadata) and setting it raises. The tests only need
      # the pdf + item anyway.
      {:ok, pdf: pdf, item: item}
    end

    test "literal search finds matching pages grouped under the PDF", %{item: item, pdf: pdf} do
      [group] = Catalogue.search_pdfs_for_item(item)

      assert group.pdf.uuid == pdf.uuid
      assert group.total_matches >= 1
      assert Enum.any?(group.hits, fn h -> h.snippet =~ "hinge" end)
    end

    test "returns [] for an item with no name", %{item: _} do
      orphan = %PhoenixKitCatalogue.Schemas.Item{name: nil, status: "active", unit: "piece"}
      assert Catalogue.search_pdfs_for_item(orphan) == []
    end
  end

  describe "enqueue_extraction/1 — graceful fallback when the :catalogue_pdf queue is unavailable" do
    # The catalogue test env never starts Oban, so `Oban.config()` is
    # unreachable and `catalogue_pdf_queue_available?/0` reports the
    # queue as not running — exactly the misconfiguration where PDFs get
    # uploaded but the queue isn't wired. The guard must refuse to
    # enqueue and flip the extraction to a terminal, visible `failed`
    # state instead of inserting a dead Oban job that never moves.
    test "flips a pending extraction to failed with an actionable message (no dead job)" do
      file_uuid = insert_file!()
      _pdf = insert_pdf!(file_uuid)
      _ext = insert_extraction!(file_uuid, %{extraction_status: "pending"})

      log =
        capture_log(fn ->
          assert {:error, :extraction_queue_unavailable} =
                   PdfLibrary.enqueue_extraction(file_uuid)
        end)

      # The refusal is logged loudly so operators notice the misconfig.
      assert log =~ "refusing to enqueue PDF extraction"

      reloaded = Repo.get(PdfExtraction, file_uuid)
      assert reloaded.extraction_status == "failed"
      assert reloaded.error_message =~ "catalogue_pdf"
      assert reloaded.error_message =~ "Oban"
    end

    test "logs a pdf.extraction_failed activity row so the failure is auditable" do
      file_uuid = insert_file!()
      pdf = insert_pdf!(file_uuid)
      _ext = insert_extraction!(file_uuid, %{extraction_status: "pending"})

      capture_log(fn ->
        assert {:error, :extraction_queue_unavailable} =
                 PdfLibrary.enqueue_extraction(file_uuid)
      end)

      assert_activity_logged("pdf.extraction_failed",
        resource_uuid: pdf.uuid,
        metadata_has: %{"file_uuid" => file_uuid}
      )
    end
  end

  describe "requeue_stuck_extractions/1 — self-heal for rows whose job never ran" do
    # Oban isn't running in this env, so each re-enqueue takes the
    # graceful fallback (logs + marks failed). We assert the *selection*
    # count — which rows the heal picks up — not the enqueue outcome.
    test "picks up pending + stale extracting, skips terminal and fresh-extracting rows" do
      pending = insert_file!()
      _ = insert_pdf!(pending)
      _ = insert_extraction!(pending, %{extraction_status: "pending"})

      stale = insert_file!()
      _ = insert_pdf!(stale)
      _ = insert_extraction!(stale, %{extraction_status: "extracting"})
      backdate_extraction!(stale, -3600)

      fresh = insert_file!()
      _ = insert_pdf!(fresh)
      _ = insert_extraction!(fresh, %{extraction_status: "extracting"})

      extracted = insert_file!()
      _ = insert_pdf!(extracted)
      _ = insert_extraction!(extracted, %{extraction_status: "extracted", page_count: 3})

      failed = insert_file!()
      _ = insert_pdf!(failed)
      _ = insert_extraction!(failed, %{extraction_status: "failed", error_message: "x"})

      # Oban is unavailable in this env, so each enqueue takes the
      # graceful-fallback path and counts as `failed` (not `requeued`) —
      # the point of this test is the *selection*: 2 rows picked up.
      capture_log(fn ->
        assert {:ok, %{requeued: 0, skipped: 0, failed: 2}} =
                 PdfLibrary.requeue_stuck_extractions()
      end)
    end

    test "picks up a row that failed because the queue was not running" do
      # The message the queue guard stores today, and the one stored before
      # it named Retry.
      for message <- [
            "PDF text extraction did not start: the :catalogue_pdf Oban queue is not running in this app. Add `catalogue_pdf` to your Oban `queues:` config (or run `mix phoenix_kit.update`), then click Retry (or Retry stuck in the PDF library).",
            "PDF text extraction did not start: the :catalogue_pdf Oban queue is not running in this app. Add `catalogue_pdf` to your Oban `queues:` config (or run `mix phoenix_kit.update`), then re-upload."
          ] do
        file_uuid = insert_file!()
        _ = insert_pdf!(file_uuid)
        _ = insert_extraction!(file_uuid, %{extraction_status: "failed", error_message: message})
      end

      other = insert_file!()
      _ = insert_pdf!(other)
      _ = insert_extraction!(other, %{extraction_status: "failed", error_message: "corrupt PDF"})

      capture_log(fn ->
        assert {:ok, %{requeued: 0, skipped: 0, failed: 2}} =
                 PdfLibrary.requeue_stuck_extractions()
      end)
    end

    test "a requeued failed row reads pending again" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "pending"})

      capture_log(fn -> PdfLibrary.enqueue_extraction(file_uuid) end)

      assert %{extraction_status: "failed"} = Repo.get(PdfExtraction, file_uuid)

      start_supervised!({Oban, repo: Repo, testing: :manual})
      assert {:ok, %{requeued: 1, failed: 0}} = PdfLibrary.requeue_stuck_extractions()

      assert %{extraction_status: "pending", error_message: nil} =
               Repo.get(PdfExtraction, file_uuid)
    end

    test "an extracting row younger than :stale_after_seconds is left alone" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "extracting"})
      backdate_extraction!(file_uuid, -120)

      capture_log(fn ->
        # 300s threshold: the 120s-old row is still considered live — not
        # selected, so nothing is touched.
        assert {:ok, %{requeued: 0, skipped: 0, failed: 0}} =
                 PdfLibrary.requeue_stuck_extractions(stale_after_seconds: 300)
      end)
    end

    test "an extracting row older than :stale_after_seconds is re-enqueued" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "extracting"})
      backdate_extraction!(file_uuid, -120)

      capture_log(fn ->
        assert {:ok, %{requeued: 0, skipped: 0, failed: 1}} =
                 PdfLibrary.requeue_stuck_extractions(stale_after_seconds: 60)
      end)
    end
  end

  # An install with a named schema (`mix phoenix_kit.install --prefix`) keeps
  # `oban_jobs` there, and `Oban.Job` carries no prefix of its own. Here Oban runs
  # in a schema of its own with `public.oban_jobs` left empty, so a check that
  # reads the wrong table finds no job and queues the file a second time.
  describe "a job already queued by an Oban in a named schema" do
    @oban_prefix "pkc_oban_prefix"

    setup do
      # Both roll back with the sandbox.
      Repo.query!("CREATE SCHEMA #{@oban_prefix}")
      Repo.query!("CREATE TABLE #{@oban_prefix}.oban_jobs (LIKE public.oban_jobs INCLUDING ALL)")

      # `testing: :manual` would verify the migrations outside the sandbox, where
      # this test's schema is not visible. The queue is configured but paused.
      start_supervised!(
        {Oban,
         repo: Repo,
         prefix: @oban_prefix,
         queues: [catalogue_pdf: [limit: 1, paused: true]],
         plugins: [],
         peer: false,
         stage_interval: :infinity,
         notifier: Oban.Notifiers.Isolated}
      )

      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "pending"})

      assert {:ok, %Oban.Job{}} = PdfLibrary.enqueue_extraction(file_uuid)
      assert extraction_jobs(@oban_prefix) == 1
      assert extraction_jobs("public") == 0

      {:ok, file_uuid: file_uuid}
    end

    test "is not queued again for the same file", %{file_uuid: file_uuid} do
      assert :ok = PdfLibrary.enqueue_extraction(file_uuid)
      assert extraction_jobs(@oban_prefix) == 1
    end

    test "is skipped by requeue_stuck_extractions/1", %{file_uuid: file_uuid} do
      uncovered = insert_file!()
      _ = insert_pdf!(uncovered)
      _ = insert_extraction!(uncovered, %{extraction_status: "pending"})

      assert {:ok, %{requeued: 1, skipped: 1, failed: 0}} =
               PdfLibrary.requeue_stuck_extractions()

      assert extraction_jobs(@oban_prefix) == 2
      assert :ok = PdfLibrary.enqueue_extraction(file_uuid)
    end

    defp extraction_jobs(prefix), do: Repo.aggregate(Oban.Job, :count, prefix: prefix)
  end

  describe "retry_extraction/2" do
    test "returns {:error, :no_extraction} when the file has no extraction row" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)

      assert {:error, :no_extraction} = PdfLibrary.retry_extraction(file_uuid)
    end

    test "accepts a %Pdf{} and surfaces the queue-unavailable error in this env" do
      file_uuid = insert_file!()
      pdf = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "failed", error_message: "boom"})

      capture_log(fn ->
        assert {:error, :extraction_queue_unavailable} = PdfLibrary.retry_extraction(pdf)
      end)
    end

    test "refuses to reset a success-terminal row without force" do
      for status <- ["extracted", "scanned_no_text"] do
        file_uuid = insert_file!()
        _ = insert_pdf!(file_uuid)
        _ = insert_extraction!(file_uuid, %{extraction_status: status, page_count: 3})

        assert {:error, :already_extracted} = PdfLibrary.retry_extraction(file_uuid)

        # Untouched — still the success terminal it was.
        assert %PdfExtraction{extraction_status: ^status} = Repo.get(PdfExtraction, file_uuid)
      end
    end

    test "force: true bypasses the success-terminal guard and re-runs" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "extracted", page_count: 3})

      # With Oban unavailable in this env the reset reaches the enqueue
      # guard and surfaces its error — proving `force` got past the
      # already_extracted short-circuit (which would have returned earlier).
      capture_log(fn ->
        assert {:error, :extraction_queue_unavailable} =
                 PdfLibrary.retry_extraction(file_uuid, force: true)
      end)
    end
  end

  describe "guarded status transitions (concurrent-worker safety)" do
    test "mark_failed does NOT clobber an already-extracted row" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "extracted", page_count: 5})

      capture_log(fn ->
        assert {:ok, :superseded} = PdfLibrary.mark_failed(file_uuid, "boom")
      end)

      # The successful extraction stands — a racing worker's failure must
      # not silently drop it (would break search).
      assert %PdfExtraction{extraction_status: "extracted", page_count: 5} =
               Repo.get(PdfExtraction, file_uuid)
    end

    test "mark_failed does NOT clobber a scanned_no_text row" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "scanned_no_text", page_count: 2})

      capture_log(fn ->
        assert {:ok, :superseded} = PdfLibrary.mark_failed(file_uuid, "boom")
      end)

      assert %PdfExtraction{extraction_status: "scanned_no_text"} =
               Repo.get(PdfExtraction, file_uuid)
    end

    test "mark_failed applies to a pending/extracting row" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "extracting"})

      capture_log(fn ->
        assert {:ok, %PdfExtraction{extraction_status: "failed", error_message: "boom"}} =
                 PdfLibrary.mark_failed(file_uuid, "boom")
      end)
    end

    test "mark_extracting is superseded when the row already reached a terminal state" do
      file_uuid = insert_file!()
      _ = insert_pdf!(file_uuid)
      _ = insert_extraction!(file_uuid, %{extraction_status: "extracted", page_count: 5})

      assert {:ok, :superseded} = PdfLibrary.mark_extracting(file_uuid)
      assert %PdfExtraction{extraction_status: "extracted"} = Repo.get(PdfExtraction, file_uuid)
    end

    test "mark_failed returns {:error, :not_found} when no extraction row exists" do
      capture_log(fn ->
        assert {:error, :not_found} = PdfLibrary.mark_failed(Ecto.UUID.generate(), "x")
      end)
    end
  end

  describe "create_pdf_from_upload/3 — new files join the host's PDF library parent folder" do
    defmodule ParentHook do
      def parent(:pdf, _actor, _subject), do: {:ok, Process.get(:pdf_library_folder)}
      def parent(_, _, _), do: nil
    end

    setup do
      MediaHooks.without_hooks()
      dir = Path.join(System.tmp_dir!(), "catalogue-pdf-#{UUIDv7.generate()}")
      File.mkdir!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      local = from(b in Storage.Bucket, where: b.provider == "local")
      {count, _} = Repo.update_all(local, set: [endpoint: Path.join(dir, "media")])
      assert count > 0
      %{tmp: Path.join(dir, "upload.pdf")}
    end

    test "a newly stored file is attached to the configured parent folder", %{tmp: tmp} do
      {:ok, folder} = Storage.create_folder(%{name: "PDF library"})
      Process.put(:pdf_library_folder, folder.uuid)

      Application.put_env(
        :phoenix_kit_catalogue,
        :attachments_parent_folder,
        {ParentHook, :parent}
      )

      user_uuid = ensure_user_uuid()
      File.write!(tmp, "not a real pdf, just unique bytes #{System.unique_integer([:positive])}")

      assert {:ok, pdf} =
               PdfLibrary.create_pdf_from_upload(tmp, "attach-probe.pdf", actor_uuid: user_uuid)

      assert Storage.get_file(pdf.file_uuid).folder_uuid == folder.uuid
    end

    test "a content-deduped (:existing) file is left where it already lives", %{tmp: tmp} do
      {:ok, elsewhere} = Storage.create_folder(%{name: "Elsewhere"})
      {:ok, pdf_folder} = Storage.create_folder(%{name: "PDF library"})
      Process.put(:pdf_library_folder, pdf_folder.uuid)

      Application.put_env(
        :phoenix_kit_catalogue,
        :attachments_parent_folder,
        {ParentHook, :parent}
      )

      user_uuid = ensure_user_uuid()
      content = "dup content #{System.unique_integer([:positive])}"
      checksum = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

      existing_uuid = insert_file!(user_uuid: user_uuid, file_checksum: checksum)
      Storage.attach_file_to_folder(Storage.get_file(existing_uuid), elsewhere.uuid)

      File.write!(tmp, content)

      assert {:ok, pdf} =
               PdfLibrary.create_pdf_from_upload(tmp, "attach-dup.pdf", actor_uuid: user_uuid)

      assert pdf.file_uuid == existing_uuid
      assert Storage.get_file(existing_uuid).folder_uuid == elsewhere.uuid
    end
  end

  describe "create_pdf_from_upload/3 — content that file rows already hold" do
    setup do
      MediaHooks.without_hooks()
      dir = Path.join(System.tmp_dir!(), "catalogue-pdf-#{UUIDv7.generate()}")
      File.mkdir!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)

      local = from(b in Storage.Bucket, where: b.provider == "local")
      {count, _} = Repo.update_all(local, set: [endpoint: Path.join(dir, "media")])
      assert count > 0

      content = "shared content #{System.unique_integer([:positive])}"
      tmp = Path.join(dir, "upload.pdf")
      File.write!(tmp, content)

      %{tmp: tmp, checksum: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)}
    end

    # Core de-duplicates per uploader, so the same bytes added by two people
    # are two file rows with one checksum.
    test "two file rows sharing the checksum do not fail the upload", ctx do
      user_uuid = ensure_user_uuid()
      other_uuid = other_user_uuid()
      mine = insert_file!(user_uuid: user_uuid, file_checksum: ctx.checksum)
      _theirs = insert_file!(user_uuid: other_uuid, file_checksum: ctx.checksum)

      assert {:ok, pdf} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "twice.pdf", actor_uuid: user_uuid)

      assert pdf.file_uuid == mine
    end

    # The job is queued after the entry is committed: a refused enqueue
    # finds the entry it is about, so the failure reaches its activity.
    test "an upload with no queue running is logged as uploaded and as failed", ctx do
      capture_log(fn ->
        assert {:ok, pdf} =
                 PdfLibrary.create_pdf_from_upload(ctx.tmp, "noqueue.pdf",
                   actor_uuid: ensure_user_uuid()
                 )

        assert_activity_logged("pdf.uploaded", resource_uuid: pdf.uuid)
        assert_activity_logged("pdf.extraction_failed", resource_uuid: pdf.uuid)
        assert %{extraction_status: "failed"} = Repo.get(PdfExtraction, pdf.file_uuid)
      end)
    end

    # Core's checksum lookup reads every library. A library entry on a file
    # of a private one would show it to people its library does not.
    test "a file of a private library is not taken into the PDF library", ctx do
      user_uuid = ensure_user_uuid()

      {:ok, library} =
        Storage.Libraries.create_system_library(
          %{"name" => "Pdf test hidden", "slug" => "pdf-test-hidden"},
          hidden: true,
          audit: false
        )

      private = insert_file!(user_uuid: other_user_uuid(), file_checksum: ctx.checksum)

      {1, _} =
        Repo.update_all(from(f in Storage.File, where: f.uuid == ^private),
          set: [library_uuid: library.uuid]
        )

      assert {:ok, pdf} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "mine.pdf", actor_uuid: user_uuid)

      assert pdf.file_uuid != private
      assert Storage.get_file(pdf.file_uuid).library_uuid != library.uuid
    end

    # The entry is written under the file's lock, the one a permanent delete
    # takes around its count-and-trash: another connection holds it here.
    test "the upload writes its entry only once it holds the file's lock", ctx do
      user_uuid = ensure_user_uuid()
      mine = insert_file!(user_uuid: user_uuid, file_checksum: ctx.checksum)
      test_pid = self()

      holder =
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo)

          Repo.transaction(fn ->
            Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
              PdfLibrary.file_lock_key(mine)
            ])

            send(test_pid, :locked)

            receive do
              :release -> :ok
            end
          end)
        end)

      assert_receive :locked, 5_000

      uploader =
        Task.async(fn ->
          PdfLibrary.create_pdf_from_upload(ctx.tmp, "locked.pdf", actor_uuid: user_uuid)
        end)

      assert Task.yield(uploader, 300) == nil, "the upload did not wait for the lock"

      send(holder.pid, :release)
      Task.await(holder)
      assert {:ok, pdf} = Task.await(uploader, 5_000)
      assert pdf.file_uuid == mine
    end

    test "a second upload reuses the file the library already holds", ctx do
      user_uuid = ensure_user_uuid()
      other_uuid = other_user_uuid()

      assert {:ok, first} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "one.pdf", actor_uuid: user_uuid)

      assert {:ok, second} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "two.pdf", actor_uuid: other_uuid)

      assert second.file_uuid == first.file_uuid
      assert second.uuid != first.uuid
    end

    test "an upload after the library's last entry was deleted gets a live file", ctx do
      user_uuid = ensure_user_uuid()

      assert {:ok, first} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "one.pdf", actor_uuid: user_uuid)

      {:ok, _} = Catalogue.permanently_delete_pdf(first, actor_uuid: user_uuid)
      assert %{status: "trashed"} = Storage.get_file(first.file_uuid)

      assert {:ok, again} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "again.pdf", actor_uuid: user_uuid)

      assert %{status: "active"} = Storage.get_file(again.file_uuid)
    end

    test "and so does someone else's upload of it, with the trashed row still there", ctx do
      user_uuid = ensure_user_uuid()
      other_uuid = other_user_uuid()

      assert {:ok, first} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "one.pdf", actor_uuid: user_uuid)

      {:ok, _} = Catalogue.permanently_delete_pdf(first, actor_uuid: user_uuid)

      assert {:ok, second} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "two.pdf", actor_uuid: other_uuid)

      assert %{status: "active"} = Storage.get_file(second.file_uuid)

      # Two rows hold the checksum now (one trashed, one live): the next
      # upload must still go through.
      assert {:ok, third} =
               PdfLibrary.create_pdf_from_upload(ctx.tmp, "three.pdf", actor_uuid: user_uuid)

      assert %{status: "active"} = Storage.get_file(third.file_uuid)
    end
  end

  defp other_user_uuid do
    ensure_user_uuid("019dffff-ffff-7fff-bfff-fffffffffffe", "pdf-library-other@example.com")
  end

  defp backdate_extraction!(file_uuid, seconds) do
    ts = DateTime.utc_now() |> DateTime.add(seconds, :second) |> DateTime.truncate(:second)

    {1, _} =
      Repo.update_all(
        from(e in PdfExtraction, where: e.file_uuid == ^file_uuid),
        set: [updated_at: ts]
      )

    :ok
  end
end
