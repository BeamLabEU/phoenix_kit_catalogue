defmodule PhoenixKitCatalogue.MixProject do
  use Mix.Project

  @version "0.55.0"
  @source_url "https://github.com/BeamLabEU/phoenix_kit_catalogue"

  def project do
    [
      app: :phoenix_kit_catalogue,
      version: @version,
      elixir: "~> 1.18",
      # Writes _build/*/phoenix-colocated/phoenix_kit_catalogue/index.js —
      # the manifest hosts import as "phoenix-colocated/phoenix_kit_catalogue".
      # Without this compiler the colocated hooks (ItemPicker's keyboard
      # handling, the QtySignal instant highlight) extract but never get a
      # manifest, so every host bundle fails to resolve the import — they
      # were silently dead on every deployment (found 2026-08-31).
      # Prepended like phx.new does: the task registers an after-:elixir
      # callback, so it must run before :elixir to attach at all.
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      elixirc_paths: elixirc_paths(Mix.env()),
      # Mix compiles test/support via elixirc_paths(:test). Only load
      # test scripts here so the support modules are defined once.
      test_load_filters: [~r/_test\.exs$/],
      test_ignore_filters: [~r{^test/support/}],
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Catalogue module for PhoenixKit — manufacturers, suppliers, and product catalogues.",
      package: package(),
      dialyzer: [plt_add_apps: [:phoenix_kit]],
      name: "PhoenixKitCatalogue",
      source_url: @source_url,
      docs: docs(),
      aliases: aliases(),
      test_coverage: [
        ignore_modules: [
          ~r/^PhoenixKitCatalogue\.Test\./,
          PhoenixKitCatalogue.DataCase,
          PhoenixKitCatalogue.LiveCase,
          PhoenixKitCatalogue.ActivityLogAssertions,
          # NimbleCSV-generated parser modules — macro-defined CSV
          # readers from the `nimble_csv` dep, not production code
          # we own. Their internal branches are NimbleCSV's contract
          # to test, not ours.
          PhoenixKitCatalogue.Import.CommaParser,
          PhoenixKitCatalogue.Import.SemicolonParser,
          PhoenixKitCatalogue.Import.TabParser
        ]
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger, :phoenix_kit],
      # The default media folder layout (`PhoenixKitCatalogue.MediaFolders`):
      # a host's own `config :phoenix_kit_catalogue, ...` replaces either key.
      env: [
        attachments_parent_folder: {PhoenixKitCatalogue.MediaFolders, :default_parent_for},
        attachments_folder_name: {PhoenixKitCatalogue.MediaFolders, :default_folder_name}
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp aliases do
    [
      quality: ["format", "credo --strict", "dialyzer"],
      "quality.ci": ["format --check-formatted", "credo --strict", "dialyzer"],
      precommit: [
        "compile --force --warnings-as-errors",
        "deps.unlock --check-unused",
        # Scan for retired Hex deps. Run via `cmd` so Hex bootstraps in a fresh
        # process — the hex.* archive tasks aren't resolvable via Mix.Task.run
        # inside an alias.
        "cmd mix hex.audit",
        "quality.ci"
      ]
    ]
  end

  # phoenix_kit deps resolve from Hex by default. For cross-repo work against a
  # local checkout, export <APP>_PATH — e.g. PHOENIX_KIT_PATH=../phoenix_kit or
  # PHOENIX_KIT_AI_PATH=../phoenix_kit_ai. Unset => the published pin, so
  # mix hex.publish is unaffected.
  defp pk_dep(app, requirement, opts \\ []) do
    env_var = String.upcase(Atom.to_string(app)) <> "_PATH"

    case System.get_env(env_var) do
      nil when opts == [] -> {app, requirement}
      nil -> {app, requirement, opts}
      path -> {app, [path: path, override: true] ++ opts}
    end
  end

  defp deps do
    [
      # Floor 3.15.0: `PhoenixKit.Migrations.ModuleChain`, which reads this
      # module's migration version, and `<.drag_handle>`,
      # `<.draggable_list>`'s extra attributes and `<.load_more has_more>`,
      # which its pages render, all arrived in it. On an older core the
      # module does not compile. The floor carries what the earlier ones
      # did: an orphan-file check (since 3.13.0) that honours a module's
      # `file_references/0` for a table outside `public` (a host with a
      # schema prefix), so on an older core it could trash the PDF
      # library's files and the item and catalogue images as orphans; and
      # two stores of the same bytes at once no longer crash the second.
      # It carries 3.12.0's admin header `page_heading` (an edit page
      # shows the record's name in the bar and "Edit <name>" in the browser
      # tab), which the form pages rely on: on an older core the bar ignores
      # it, and the edit pages, which no longer carry a record crumb, would
      # lose the link back to the record's level. And everything the
      # earlier floors did: 3.10.0's Content-Security-Policy support
      # (`PhoenixKitWeb.CSP`, and a CSP-clean `<.input>` and
      # `<.preview_card>`, which this module renders), so the module works
      # under a nonce policy on every core the pin admits, and 3.5.0's
      # machine API (`PhoenixKit.API.Tool`, `api_tools/0`,
      # `Activity.log_many/2`), the shared toolkits (`PhoenixKitWeb.Actor`,
      # `TreePicker`, `ResourceFolders`, `PhoenixKitWeb.Attachments`,
      # `Users.ViewPrefs`) and the `file_references/0` and
      # `expected_schema/0` callbacks.
      # Patch-precise floor in the compound form, so the ceiling stays open
      # through every core 3.x (see test/core_pin_conformance_test.exs).
      pk_dep(:phoenix_kit, ">= 3.15.0 and < 4.0.0"),
      # mdex_native (pulled in transitively through phoenix_kit's mdex dep)
      # builds from source when MDEX_NATIVE_BUILD=1 is set in the
      # environment; that path requires rustler itself, not just
      # rustler_precompiled. Same declaration as phoenix_kit's own mix.exs.
      {:rustler, ">= 0.0.0", optional: true},
      # The translation sweep worker is a source for
      # `PhoenixKitAI.TranslationSweep`, first shipped in phoenix_kit_ai 0.24.0;
      # the pin has since moved to 0.27.
      pk_dep(:phoenix_kit_ai, "~> 0.27"),
      # Attribute sets ride the entities engine as MANAGED blueprints
      # (2026-08-18 rework). The Managed contract + on_behalf_of write
      # path ship in entities > 0.4.0; on an older entities the feature
      # cleanly reports :entities_disabled (AttributeSets checks for
      # the Managed module, not just enabled?). Local dev/tests:
      # PHOENIX_KIT_ENTITIES_PATH=../phoenix_kit_entities.
      pk_dep(:phoenix_kit_entities, "~> 0.7"),
      # Comments stay a SOFT runtime dependency (every call in lib/ is
      # guarded with Code.ensure_loaded?, and lib/ must keep compiling
      # without the package). Test-only, so the suite can render the real
      # CommentsComponent inside the item form's supplier-comments modal
      # and prove the {:leaf_changed, …} hop and the per-row threads —
      # neither is coverable otherwise. Local dev:
      # PHOENIX_KIT_COMMENTS_PATH=../phoenix_kit_comments.
      pk_dep(:phoenix_kit_comments, "~> 0.5", only: :test),
      {:phoenix_live_view, "~> 1.1"},
      {:xlsx_reader, "~> 0.8"},
      # Used directly by the CSV import parser (NimbleCSV.define/2). Declared
      # explicitly rather than relying on the transitive pull through
      # :phoenix_kit, so the import pipeline doesn't silently break if core
      # ever drops it.
      {:nimble_csv, "~> 1.2"},
      # Same reasoning for the PRO100 estimate-template parser. xmerl (OTP) was
      # tried first and rejects the file: the export declares no encoding and
      # carries Estonian and Cyrillic text, so xmerl fails on the first "ö".
      # Saxy decodes UTF-8 natively and resolves no external entities, which
      # matters for a file that arrives from outside.
      {:saxy, "~> 1.6"},
      # PDF text extraction engine (pdfium — Chrome's PDF core — as a
      # precompiled NIF fetched during deps.get, so hosts need NO system
      # packages for PDF search). Poppler, when installed, stays as the
      # fallback engine — see Catalogue.PdfEngines and
      # dev_docs/guides/2026-08-16-pdf-extraction-engines.md for the benchmark
      # that picked pdfium (98.4–100% word recall vs pdftotext).
      {:ex_pdfium, "~> 0.6"},
      {:ex_doc, "~> 0.39", only: :dev, runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      # Test-only: LazyHtml parses rendered HTML so Phoenix.LiveViewTest
      # can assert on LiveView output in `live/2` and friends.
      {:lazy_html, ">= 0.1.0", only: :test}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      # Hex includes ignored files below each listed directory. Ship the
      # translations, hooks and PDF viewer without local storage or uploads.
      files: ~w(lib priv/gettext priv/static/assets priv/static/pdfjs guides
                .formatter.exs mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "PhoenixKitCatalogue",
      filter_modules: &doc_module?/2,
      skip_code_autolink_to: &skip_autolink?/1,
      # Tags in this repo are v-prefixed, not bare version numbers — a bare ref
      # points at a tag that does not exist and 404s every HexDocs source link.
      source_ref: "v#{@version}",
      extras: [
        "guides/smart_catalogues.md": [title: "Smart Catalogues"]
      ],
      groups_for_extras: [
        Guides: ~r"guides/.+\.md"
      ]
    ]
  end

  # Namespaces kept off HexDocs: hex.pm's search index keeps every version of
  # every package, and phoenix_kit's search was switched off for size. LiveViews,
  # components and workers are reached through the context modules, never called.
  # The namespace's own top-level module stays documented; only submodules are
  # filtered.
  @undocumented_prefixes ~w(
    PhoenixKitCatalogue.Web.
    PhoenixKitCatalogue.Workers.
    PhoenixKitCatalogue.Import.Source.
  )

  # ExDoc `:filter_modules` callback. Also hides `*Worker` modules.
  defp doc_module?(module, _metadata) do
    name = inspect(module)

    not (Enum.any?(@undocumented_prefixes, &String.starts_with?(name, &1)) or
           String.ends_with?(name, "Worker"))
  end

  # Keeps backticked mentions of hidden modules as plain code, not dead links.
  defp skip_autolink?(reference) do
    Enum.any?(@undocumented_prefixes, &String.starts_with?(reference, &1))
  end
end
