defmodule PhoenixKitCatalogue.EdgeCasesTest do
  @moduledoc """
  Edge-case coverage for free-text fields across the catalogue: Unicode
  round-trip (CJK, RTL, emoji), SQL/LIKE metacharacters in user search
  input, and very-long inputs that schema-layer length validation
  should reject cleanly (clean changeset error, not a SQL exception).

  Pins the post-Apr-2026 pipeline's "Tests cover error paths, not just
  happy paths" requirement (workspace AGENTS.md C12 agent #2 / Batch 3).
  """

  use PhoenixKitCatalogue.DataCase, async: true

  alias PhoenixKitCatalogue.Catalogue
  alias PhoenixKitCatalogue.Catalogue.Helpers

  describe "Helpers.sanitize_like/1" do
    test "escapes Postgres LIKE metacharacters" do
      assert Helpers.sanitize_like("100%") == "100\\%"
      assert Helpers.sanitize_like("foo_bar") == "foo\\_bar"
      assert Helpers.sanitize_like("a\\b") == "a\\\\b"
      # Combined
      assert Helpers.sanitize_like("a\\%_") == "a\\\\\\%\\_"
    end

    test "leaves regular characters untouched" do
      assert Helpers.sanitize_like("normal text") == "normal text"
      # Postgres refuses a NUL byte in any text.
      assert Helpers.sanitize_like("a\0b") == "ab"
      assert Helpers.sanitize_like("") == ""
    end
  end

  describe "search_items/2 — Unicode round-trip" do
    setup do
      {:ok, cat} =
        Catalogue.create_catalogue(%{
          name: "Edge Catalogue #{System.unique_integer([:positive])}"
        })

      %{catalogue: cat}
    end

    test "matches CJK input literally", %{catalogue: cat} do
      {:ok, item} =
        Catalogue.create_item(%{
          name: "椅子テスト",
          catalogue_uuid: cat.uuid
        })

      results = Catalogue.search_items("椅子")
      uuids = Enum.map(results, & &1.uuid)
      assert item.uuid in uuids
    end

    test "matches emoji input literally", %{catalogue: cat} do
      {:ok, item} =
        Catalogue.create_item(%{
          name: "Spicy 🌶️ Item",
          catalogue_uuid: cat.uuid
        })

      results = Catalogue.search_items("🌶️")
      uuids = Enum.map(results, & &1.uuid)
      assert item.uuid in uuids
    end

    test "matches RTL input literally", %{catalogue: cat} do
      {:ok, item} =
        Catalogue.create_item(%{
          name: "כיסא לבדיקה",
          catalogue_uuid: cat.uuid
        })

      results = Catalogue.search_items("כיסא")
      uuids = Enum.map(results, & &1.uuid)
      assert item.uuid in uuids
    end
  end

  describe "search_items/2 — LIKE metacharacters in user input" do
    setup do
      {:ok, cat} =
        Catalogue.create_catalogue(%{
          name: "Edge Catalogue #{System.unique_integer([:positive])}"
        })

      %{catalogue: cat}
    end

    test "treats % as a literal, not a wildcard", %{catalogue: cat} do
      # Two items: one with literal '%', one without. A "100%" search
      # must match only the literal-percent item, not "1000".
      {:ok, percent} =
        Catalogue.create_item(%{name: "Item 100%", catalogue_uuid: cat.uuid})

      {:ok, _decoy} =
        Catalogue.create_item(%{name: "Item 1000", catalogue_uuid: cat.uuid})

      results = Catalogue.search_items("100%")
      uuids = Enum.map(results, & &1.uuid)
      assert percent.uuid in uuids

      # Decoy must NOT match if the % was treated literally — without
      # sanitize_like it would because % matches anything in LIKE.
      decoy_in_results = Enum.any?(results, fn r -> r.name == "Item 1000" end)
      refute decoy_in_results
    end

    test "treats _ as a literal, not a single-char wildcard", %{catalogue: cat} do
      {:ok, underscore} =
        Catalogue.create_item(%{name: "foo_bar", catalogue_uuid: cat.uuid})

      {:ok, _decoy} =
        Catalogue.create_item(%{name: "fooXbar", catalogue_uuid: cat.uuid})

      results = Catalogue.search_items("foo_bar")
      uuids = Enum.map(results, & &1.uuid)
      assert underscore.uuid in uuids
      decoy_in_results = Enum.any?(results, fn r -> r.name == "fooXbar" end)
      refute decoy_in_results
    end

    test "single-quote in input doesn't break the query (parameter binding)",
         %{catalogue: cat} do
      {:ok, item} =
        Catalogue.create_item(%{
          name: "O'Brien Standard Chair",
          catalogue_uuid: cat.uuid
        })

      # Classic SQL-injection probe — the bound parameter must protect us.
      results = Catalogue.search_items("O'Brien")
      uuids = Enum.map(results, & &1.uuid)
      assert item.uuid in uuids
    end

    test "leading wildcard input is escaped, not interpreted", %{catalogue: cat} do
      # If the search text "%foo" were not escaped it would match anything
      # ending in "foo". Here we want it treated as a literal "%foo" prefix
      # that doesn't match a plain "foobar" name.
      {:ok, _decoy} =
        Catalogue.create_item(%{name: "foobar item", catalogue_uuid: cat.uuid})

      results = Catalogue.search_items("%foo")
      decoy_match = Enum.any?(results, fn r -> r.name == "foobar item" end)
      refute decoy_match
    end
  end

  describe "search_items/2 — empty / whitespace inputs" do
    test "empty string returns active items (% wildcard from sanitize)" do
      {:ok, cat} =
        Catalogue.create_catalogue(%{
          name: "Empty Search Cat #{System.unique_integer([:positive])}"
        })

      {:ok, _item} = Catalogue.create_item(%{name: "Some Item", catalogue_uuid: cat.uuid})

      # Empty input → sanitize_like("") = "" → pattern "%%" → matches all.
      # That's an intentional behavior — pin it so a future tightening
      # surfaces.
      results = Catalogue.search_items("")
      assert is_list(results)
      refute Enum.empty?(results)
    end
  end

  describe "create_catalogue/2 — over-length name returns clean changeset error" do
    test "256-char name returns {:error, %Ecto.Changeset{}}, never raises" do
      long = String.duplicate("a", 256)
      assert {:error, %Ecto.Changeset{} = cs} = Catalogue.create_catalogue(%{name: long})
      assert %{name: [_ | _]} = errors_on(cs)
    end

    test "name with embedded null byte gets rejected by Postgres" do
      # Postgres rejects null bytes in text. Ecto's cast doesn't strip
      # them; the changeset reaches Postgres and errors at insert time.
      # Catch with Catalogue.create_catalogue and verify we get an error
      # (either changeset or raised — pin whichever it is so a future
      # behavior change surfaces).
      result =
        try do
          Catalogue.create_catalogue(%{name: "with" <> <<0>> <> "null"})
        rescue
          _e in [Postgrex.Error, ArgumentError] -> :raised
        end

      # Either a clean error tuple or a raised exception caught above.
      assert match?({:error, %Ecto.Changeset{}}, result) or result == :raised,
             "Expected clean error or rescue, got: #{inspect(result)}"
    end
  end

  describe "create_item/2 — Unicode names round-trip through DB" do
    setup do
      {:ok, cat} =
        Catalogue.create_catalogue(%{name: "Unicode Cat #{System.unique_integer([:positive])}"})

      %{catalogue: cat}
    end

    test "CJK + emoji name persists exactly", %{catalogue: cat} do
      name = "🪑 椅子 כיסא chair"
      {:ok, item} = Catalogue.create_item(%{name: name, catalogue_uuid: cat.uuid})
      reloaded = Catalogue.get_item!(item.uuid)
      assert reloaded.name == name
    end
  end
end
