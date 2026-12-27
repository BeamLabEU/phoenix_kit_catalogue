defmodule PhoenixKitCatalogue do
  @version Mix.Project.config()[:version]
  @parsed_version Version.parse!(@version)

  @moduledoc """
  Catalogue module for PhoenixKit.

  Manages product catalogues with categories and items.
  Designed for manufacturing companies (e.g., kitchen/furniture producers) that need
  to organize materials and components.

  Suppliers and manufacturers are NOT managed here: both are companies in the
  CRM module, holding the `supplier` / `manufacturer` role. This module
  keeps only the per-item sourcing facts (cost, SKU, lead time) and resolves the
  supplier's identity through `PhoenixKitCatalogue.Catalogue.Suppliers`.

  ## Installation

  Requires Elixir 1.18 or later in the 1.x series and PhoenixKit
  `>= 3.14.1 and < 4.0.0`. Add this dependency to the host's `mix.exs`.

      {:phoenix_kit_catalogue, "~> #{@parsed_version.major}.#{@parsed_version.minor}"}

  Run `mix deps.get` and `mix phoenix_kit.update` in the host, then enable
  **Catalogues** in **Admin > Modules**. Follow the
  [JavaScript setup](https://github.com/BeamLabEU/phoenix_kit_catalogue#javascript-hooks-required-for-the-interactive-components)
  to register the LiveView hooks.

  ## Structure

  - **Manufacturers / Suppliers** — CRM companies (see above); the local
    tables are the fallback for a host without CRM
  - **Catalogues** — top-level groupings (e.g., "Kitchen Furniture", "Plumbing")
  - **Categories** — subdivisions within a catalogue (e.g., "Cabinet Frames", "Doors")
  - **Items** — individual products with SKU, price, unit of measure
  """

  use PhoenixKit.Module

  require Logger

  alias PhoenixKit.Dashboard.Tab
  alias PhoenixKit.Settings
  alias PhoenixKit.Users.Auth.Scope
  alias PhoenixKit.Users.Permissions
  alias PhoenixKitCatalogue.Catalogue.ActivityLog
  alias PhoenixKitCatalogue.Workers.TranslationSweepWorker

  # ===========================================================================
  # Required callbacks
  # ===========================================================================

  @impl PhoenixKit.Module
  def module_key, do: "catalogue"

  @impl PhoenixKit.Module
  def migration_module, do: PhoenixKitCatalogue.Migrations

  @doc """
  Returns the schema manifest used by `mix phoenix_kit.repair` and
  `mix phoenix_kit.doctor` to check the catalogue tables.
  """
  @impl PhoenixKit.Module
  def expected_schema, do: PhoenixKitCatalogue.ExpectedSchema

  @doc """
  The places in this module's tables that point at a stored file; see
  `PhoenixKitCatalogue.FileReferences`.
  """
  @impl PhoenixKit.Module
  def file_references, do: PhoenixKitCatalogue.FileReferences.pairs()

  @impl PhoenixKit.Module
  # The plural, as every page says it ("Catalogues / …" in the header, the
  # index's title): the module was named "Catalogue" while its pages said
  # "Catalogues", and the boss asked for one name (2026-09-19). Core's
  # Modules page translates both.
  def module_name, do: "Catalogues"

  @impl PhoenixKit.Module
  def enabled? do
    Settings.get_boolean_setting("catalogue_enabled", false)
  rescue
    _ -> false
  catch
    # Sandbox-owner-exited race: a non-DataCase test calls `enabled?/0`
    # right as a sibling test's owner pid has stopped. The pool checkout
    # exits before we even reach the `rescue` clause, so we have to
    # `catch :exit` separately. Returning `false` is correct — if we
    # can't read the setting, the module is effectively disabled.
    :exit, _ -> false
  end

  @impl PhoenixKit.Module
  def enable_system do
    result =
      Settings.update_boolean_setting_with_module("catalogue_enabled", true, module_key())

    ActivityLog.log(%{
      action: "catalogue_module.enabled",
      mode: "manual",
      resource_type: "module",
      metadata: %{"module_key" => module_key()}
    })

    # The boot seed skips a disabled module, so a host that booted with it
    # off has no tick waiting. Does nothing unless the sweep is on.
    _ = TranslationSweepWorker.ensure_scheduled_if_enabled()

    result
  end

  @impl PhoenixKit.Module
  def disable_system do
    result =
      Settings.update_boolean_setting_with_module("catalogue_enabled", false, module_key())

    ActivityLog.log(%{
      action: "catalogue_module.disabled",
      mode: "manual",
      resource_type: "module",
      metadata: %{"module_key" => module_key()}
    })

    result
  end

  # ===========================================================================
  # Optional callbacks
  # ===========================================================================

  @impl PhoenixKit.Module
  def version, do: @version

  @impl PhoenixKit.Module
  def route_module, do: PhoenixKitCatalogue.Web.Routes

  @doc """
  Registers record links for the Activity feed and supplier comment threads
  for Comments. Hosts can override the resolver in `:comment_resource_handlers`.
  """
  @impl PhoenixKit.Module
  def resource_links do
    %{PhoenixKitCatalogue.Catalogue.supplier_comment_resource_type() => __MODULE__}
    |> Map.merge(record_links())
  end

  # Every catalogue row an activity entry can name, pointed at the page that
  # shows it. Core renders the Subject of an Activity entry as a plain uuid
  # until a type resolves here — the owner opened an event and had no way
  # through to what it happened to (boss via Max, 2026-09-20).
  #
  # These are TEMPLATES, not a resolver module: core fills `:uuid` and
  # `:metadata.<key>` from the entry it already holds, so a link costs no
  # query at all. Paths are RAW — core applies the prefix and locale once at
  # render, and pre-applying them would double up.
  #
  # `{path, the metadata key that names the row}`. The title key differs per
  # type because the logs do: a PDF is known by its filename, everything else
  # by its name. Core falls back to "<type> <short-uuid>" when the key is
  # missing, so a link never renders blank. Pinned by
  # `test/activity_resource_links_test.exs`.
  @record_links %{
    "item" => {"/admin/catalogues/items/:uuid/edit", "name"},
    "category" => {"/admin/catalogues/categories/:uuid/edit", "name"},
    "catalogue" => {"/admin/catalogues/:uuid", "name"},
    "pdf" => {"/admin/catalogues/pdfs/:uuid", "original_filename"},
    "attribute_group" => {"/admin/catalogues/attributes/:uuid/edit", "name"},
    # A folder is not a page of its own — it is a location on the index.
    "folder" => {"/admin/catalogues?folder=:uuid", "name"},
    # A supplier row belongs to its item's Suppliers tab, so the link goes to
    # the ITEM — metadata.item_uuid, not the join row's own uuid.
    "item_supplier_info" => {"/admin/catalogues/items/:metadata.item_uuid/edit", "name"}
  }

  @doc false
  # The resource types this module deep-links, for the conformance test.
  @spec record_link_types() :: [String.t()]
  def record_link_types, do: Map.keys(@record_links)

  defp record_links do
    Map.new(@record_links, fn {type, {path, title_key}} ->
      {type, %{"path" => path, "title" => ":metadata.#{title_key}"}}
    end)
  end

  @doc """
  Resolver for supplier comment threads (`"catalogue_item_supplier"`): turns
  thread uuids into `%{uuid => %{title, path}}` chips, so a "he promised a
  discount" note links back to the item's Suppliers tab from the central
  Comments admin and the Activity feed.

  Registered automatically through `resource_links/0`. Paths are RAW (no URL
  prefix) — core applies the prefix/locale once at render.

  See `PhoenixKitCatalogue.Catalogue.SupplierComments` for the thread model.
  """
  @spec resolve_comment_resources([binary()]) :: %{binary() => map()}
  def resolve_comment_resources(uuids) when is_list(uuids),
    do: PhoenixKitCatalogue.Catalogue.resolve_supplier_comment_resources(uuids)

  @impl PhoenixKit.Module
  def css_sources, do: [:phoenix_kit_catalogue]

  @impl PhoenixKit.Module
  @spec media_reorganizer() :: module()
  def media_reorganizer, do: PhoenixKitCatalogue.MediaReorganizer

  @doc "Returns the admin tools exposed through the shop API. See `PhoenixKitCatalogue.API.tools/1`."
  @impl PhoenixKit.Module
  def api_tools, do: PhoenixKitCatalogue.API.tools()

  @doc "Returns the supervision children PhoenixKit starts for Catalogues."
  @impl PhoenixKit.Module
  def children do
    # DeleteGuards registers both entities delete guards at boot — the
    # attribute sets' (a set with item attachments cannot be deleted) and
    # the supplier fields' under its own owner key — one after the other
    # from one temporary task: registered from two tasks they raced, and
    # one guard went missing. AttributeSets runs its legacy migration and
    # backfill once per boot; OrphanPruner prunes item attachments when a
    # set blueprint is deleted out-of-band.
    #
    # TranslationSweepWorker seeds its own self-rescheduling chain
    # (`ensure_scheduled/0`) the same way — a temporary boot task, not a
    # long-lived process.
    [
      PhoenixKitCatalogue.Catalogue.DeleteGuards,
      PhoenixKitCatalogue.Catalogue.AttributeSets,
      PhoenixKitCatalogue.Catalogue.AttributeSets.OrphanPruner,
      PhoenixKitCatalogue.Workers.TranslationSweepWorker
    ]
  end

  @impl PhoenixKit.Module
  def js_sources do
    [
      %{
        app: :phoenix_kit_catalogue,
        file: "static/assets/phoenix_kit_catalogue.js",
        global: "PhoenixKitCatalogueHooks"
      }
    ]
  end

  @spec ai_translatables() :: [{String.t(), module()}]
  def ai_translatables do
    [
      {"catalogue", PhoenixKitCatalogue.AITranslatable},
      {"catalogue_category", PhoenixKitCatalogue.AITranslatable},
      {"catalogue_item", PhoenixKitCatalogue.AITranslatable},
      {"catalogue_attribute_group", PhoenixKitCatalogue.AITranslatable},
      {"catalogue_attribute", PhoenixKitCatalogue.AITranslatable},
      {"catalogue_attribute_value", PhoenixKitCatalogue.AITranslatable},
      {"catalogue_set_label", PhoenixKitCatalogue.AITranslatable.Sets},
      {"catalogue_set_value", PhoenixKitCatalogue.AITranslatable.Sets}
    ]
  end

  @impl PhoenixKit.Module
  def permission_metadata do
    %{
      key: module_key(),
      label: "Catalogues",
      icon: "hero-rectangle-stack",
      description: "Product catalogue management for items and categories",
      # The base key opens and edits every catalogue. Settings → Catalogues
      # is site-wide instead: it runs the background AI-translation sweep
      # (its schedule, batch size and target languages, and the AI cost they
      # carry) and sets list and item-form behaviour for every editor, so it
      # takes this key on top. `migrate_legacy/0` grants it once to every role
      # that held the base key before it existed.
      sub_permissions: [
        %{
          key: "settings",
          label: "Change the catalogue settings",
          description:
            "Open Settings → Catalogues: the AI translation sweep's schedule, batch size and languages, and the list and item-form preferences every editor gets"
        }
      ]
    }
  end

  @settings_permission "catalogue.settings"

  # Set once `catalogue.settings` has been carried to the roles that held the
  # base key before it existed, so it never runs again and an Owner's revoke
  # sticks.
  @settings_backfill_key "catalogue_settings_backfilled"

  @doc "The permission key that opens Settings → Catalogues."
  @spec settings_permission() :: String.t()
  def settings_permission, do: @settings_permission

  @doc """
  Whether `scope` may open and change Settings → Catalogues
  (`catalogue.settings`, which needs the base key too).

  `Scope.can?/2` rather than a raw lookup: the page does not hold the
  module's on/off switch (Admin → Modules does), so requiring the module to
  be enabled costs nothing, and core refuses a disabled module's pages before
  mount anyway.
  """
  @spec can_change_settings?(term()) :: boolean()
  def can_change_settings?(%Scope{} = scope), do: Scope.can?(scope, @settings_permission)
  def can_change_settings?(_), do: false

  @impl PhoenixKit.Module
  @doc """
  One-time data repairs core runs at boot. Grants `catalogue.settings` once
  to every role that already holds `catalogue`, so nobody loses the settings
  page they could open before the key was split out; a role created or
  granted `catalogue` later gets the narrow meaning. The flag is set only
  after every grant succeeded, so a failed pass retries next boot.
  """
  def migrate_legacy, do: backfill_settings_permission()

  @doc false
  # `grant` is `Permissions.grant_permission/3` (never a raw insert: it
  # refreshes the affected users' live scopes); the tests pass a failing one
  # to prove the flag stays unset.
  @spec backfill_settings_permission(function()) :: :ok | {:error, term()}
  def backfill_settings_permission(grant \\ &Permissions.grant_permission/3) do
    if Settings.get_setting(@settings_backfill_key) == "true" do
      :ok
    else
      with {:ok, role_uuids} <- roles_lacking(module_key(), @settings_permission),
           [] <-
             role_uuids
             |> Enum.map(&grant.(&1, @settings_permission, nil))
             |> Enum.reject(&match?({:ok, _}, &1)),
           {:ok, _} <-
             Settings.update_setting_with_module(@settings_backfill_key, "true", module_key()) do
        :ok
      else
        {:error, :lookup_failed} = error ->
          backfill_failed(:lookup_failed)
          error

        failures when is_list(failures) ->
          backfill_failed({:grants_failed, length(failures)})

        {:error, reason} ->
          backfill_failed({:flag_not_saved, reason})
      end
    end
  rescue
    error -> backfill_failed(error.__struct__)
  catch
    :exit, _reason -> backfill_failed(:exit)
  end

  defp backfill_failed(reason) do
    Logger.warning(
      "[Catalogue] #{@settings_permission} backfill did not complete, will retry on next boot: #{inspect(reason)}"
    )

    {:error, reason}
  end

  # Roles holding `base` but not `key`, read with queries that RAISE on a
  # database error. Core's `Permissions.get_permissions_for_role/1` and
  # `roles_with_permission/1` answer `[]` for a failed query, which would
  # read as "nobody holds the base key" and set the flag for good.
  @doc false
  @spec roles_lacking(String.t(), String.t()) :: {:ok, [term()]} | {:error, :lookup_failed}
  def roles_lacking(base, key) do
    import Ecto.Query, only: [from: 2]

    repo = PhoenixKit.RepoHelper.repo()

    holders =
      repo.all(
        from(rp in PhoenixKit.Users.RolePermission,
          where: rp.module_key == ^base,
          select: rp.role_uuid
        )
      )

    have =
      from(rp in PhoenixKit.Users.RolePermission,
        where: rp.module_key == ^key,
        select: rp.role_uuid
      )
      |> repo.all()
      |> MapSet.new()

    {:ok, holders |> Enum.uniq() |> Enum.reject(&MapSet.member?(have, &1))}
  rescue
    _ -> {:error, :lookup_failed}
  end

  @impl PhoenixKit.Module
  def admin_tabs do
    [
      # Main tab — parent container, redirects to first subtab.
      # match: :prefix keeps subtabs open on any /catalogue/* subpage;
      # highlight_with_subtabs: false suppresses parent highlight when a subtab is active.
      # Note: parent highlights on hidden subpages (e.g. /catalogue/new) — acceptable tradeoff.
      %Tab{
        id: :admin_catalogue,
        label: "Catalogues",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-rectangle-stack",
        path: "catalogues",
        priority: 660,
        level: :admin,
        permission: module_key(),
        match: :prefix,
        group: :admin_modules,
        subtab_display: :when_active,
        highlight_with_subtabs: false,
        redirect_to_first_subtab: true,
        live_view: {PhoenixKitCatalogue.Web.CataloguesLive, :index}
      },
      # Subtabs. The first is "All catalogues", not a second "Catalogues"
      # under the parent of that name (the kit's idiom: Posts → All Posts).
      %Tab{
        id: :admin_catalogue_list,
        label: "All catalogues",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-rectangle-stack",
        path: "catalogues",
        priority: 661,
        level: :admin,
        permission: module_key(),
        # Regex match so this subtab stays highlighted on every page
        # that conceptually belongs to it — the catalogues list, the
        # catalogue detail/new/edit pages, the nested item/category
        # new/edit pages — while explicitly excluding the sibling
        # subtab paths (attributes, import, events).
        #
        # Without this, hidden subtabs with literal `:uuid` segments
        # (e.g. "catalogues/:uuid/edit") never match a real URL, so the
        # parent "Catalogues" tab is the only thing that lights up on
        # detail/form pages — which looks wrong in the sidebar.
        match:
          {:regex,
           ~r"^/admin/catalogues(/(?!attributes|import|export|events|pdfs|translations).*)?$"},
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.CataloguesLive, :index}
      },
      # Attributes tab — reusable attribute groups. `match: :prefix` keeps
      # it lit on the hidden new/edit subpages below.
      %Tab{
        id: :admin_catalogue_attributes,
        label: "Attributes",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-swatch",
        path: "catalogues/attributes",
        priority: 664,
        level: :admin,
        permission: module_key(),
        match: :prefix,
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.CataloguesLive, :attribute_groups}
      },
      # Attribute group forms — hidden; declared here (long before the
      # `catalogue/:uuid` wildcard) so the literal "attributes" segment
      # wins the route match.
      %Tab{
        id: :admin_catalogue_attribute_group_new,
        label: "New attribute group",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-plus",
        path: "catalogues/attributes/new",
        priority: 668,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.AttributeGroupFormLive, :new}
      },
      %Tab{
        id: :admin_catalogue_attribute_group_edit,
        label: "Edit Attribute Group",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-pencil-square",
        path: "catalogues/attributes/:uuid/edit",
        priority: 669,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.AttributeGroupFormLive, :edit}
      },
      # Import tab
      %Tab{
        id: :admin_catalogue_import,
        label: "Import",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-arrow-down-tray",
        path: "catalogues/import",
        priority: 665,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.ImportLive, :index}
      },
      # Export tab
      %Tab{
        id: :admin_catalogue_export,
        label: "Export",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-arrow-up-tray",
        path: "catalogues/export",
        priority: 666,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.ExportLive, :index}
      },
      # Events tab
      %Tab{
        id: :admin_catalogue_events,
        label: "Events",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-clock",
        path: "catalogues/events",
        priority: 667,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.EventsLive, :index}
      },
      # PDF library — visible subtab. Sits last among the visible
      # subtabs (after Events, priority 665).
      %Tab{
        id: :admin_catalogue_pdfs,
        label: "PDFs",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-document-text",
        path: "catalogues/pdfs",
        priority: 690,
        level: :admin,
        permission: module_key(),
        match: :prefix,
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.PdfLibraryLive, :index}
      },
      # PDF detail — hidden subtab; must be declared BEFORE
      # `catalogue/:uuid` so Phoenix matches the literal "pdfs" segment
      # first instead of treating it as a UUID.
      %Tab{
        id: :admin_catalogue_pdf_detail,
        label: "PDF",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-document-text",
        path: "catalogues/pdfs/:uuid",
        priority: 691,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.PdfDetailLive, :show}
      },
      # Translations — visible subtab (block-6 plan, Task 5). Literal
      # "translations" segment; must stay before `catalogue/:uuid` below.
      %Tab{
        id: :admin_catalogue_translations,
        label: "Translations",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-language",
        path: "catalogues/translations",
        priority: 692,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        live_view: {PhoenixKitCatalogue.Web.TranslationsLive, :index}
      },
      # Static paths MUST come before wildcard :uuid paths
      # so Phoenix router matches them first.

      # Catalogue — static paths
      %Tab{
        id: :admin_catalogue_new,
        label: "New catalogue",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-plus",
        path: "catalogues/new",
        priority: 666,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.CatalogueFormLive, :new}
      },
      # Categories — static edit path before catalogue :uuid wildcard
      %Tab{
        id: :admin_catalogue_category_edit,
        label: "Edit Category",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-pencil-square",
        path: "catalogues/categories/:uuid/edit",
        priority: 671,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.CategoryFormLive, :edit}
      },
      # Items — static edit path before catalogue :uuid wildcard
      %Tab{
        id: :admin_catalogue_item_edit,
        label: "Edit Item",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-pencil-square",
        path: "catalogues/items/:uuid/edit",
        priority: 672,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.ItemFormLive, :edit}
      },
      # Wildcard :uuid routes LAST — these catch anything not matched above
      %Tab{
        id: :admin_catalogue_detail,
        label: "Catalogue",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-rectangle-stack",
        path: "catalogues/:uuid",
        priority: 673,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.CatalogueDetailLive, :show}
      },
      %Tab{
        id: :admin_catalogue_edit,
        label: "Edit Catalogue",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-pencil-square",
        path: "catalogues/:uuid/edit",
        priority: 674,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.CatalogueFormLive, :edit}
      },
      %Tab{
        id: :admin_catalogue_category_new,
        label: "New category",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-plus",
        path: "catalogues/:catalogue_uuid/categories/new",
        priority: 675,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.CategoryFormLive, :new}
      },
      %Tab{
        id: :admin_catalogue_item_new,
        label: "New item",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-plus",
        path: "catalogues/:catalogue_uuid/items/new",
        priority: 676,
        level: :admin,
        permission: module_key(),
        parent: :admin_catalogue,
        visible: false,
        live_view: {PhoenixKitCatalogue.Web.ItemFormLive, :new}
      }
    ]
  end

  @impl PhoenixKit.Module
  def settings_tabs do
    [
      Tab.new!(
        id: :admin_settings_catalogue,
        label: "Catalogues",
        gettext_backend: PhoenixKitCatalogue.Gettext,
        gettext_domain: "default",
        icon: "hero-rectangle-stack",
        path: "catalogues",
        # Between Posts (922) and Comments (924): Settings orders its module
        # entries by priority, and this is where "Catalogues" reads in that
        # run of names.
        priority: 923,
        level: :admin,
        parent: :admin_settings,
        permission: @settings_permission,
        live_view: {PhoenixKitCatalogue.Web.SettingsLive, :settings},
        # What the Settings overview (`/admin/settings`) says about the page
        # and what its search finds. The page has no tabs of its own, so
        # every group opens the page. The description, the group labels and
        # the items are msgids of this module's catalogue, the groups and
        # items being the ones the page itself shows
        # (`test/web/settings_live_test.exs` holds the two together);
        # `keywords` are matched, never shown and not translated.
        metadata: %{
          description: "Background AI translation, and how the lists and the item form behave",
          keywords: "catalog catalogue products items",
          search: [
            %{
              label: "Lists",
              keywords: "context menu right click",
              items: ["Right-click a row for its actions"]
            },
            %{
              label: "Item form",
              keywords: "seo slug url",
              items: ["Show the URL slug and SEO fields"]
            },
            %{
              label: "AI translation sweep",
              keywords: "translate languages schedule interval",
              items: [
                "Run the sweep automatically",
                "Minutes between runs",
                "Most jobs queued at once",
                "Languages to translate into"
              ]
            }
          ]
        }
      )
    ]
  end
end
