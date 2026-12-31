# AGENTS.md

Guidance for AI agents working on `phoenix_kit_catalogue`.

## Overview

Product catalogue management as a pluggable PhoenixKit module: manufacturers,
suppliers, catalogues, nested categories and items, with soft-delete,
multilingual names/descriptions, move operations, attribute sets, a PDF library
and import/export. Admin-only LiveView UI; no public routes of its own; the shop API tools are served by core. Deep feature
semantics live in module `@moduledoc`s and `dev_docs/` — this file holds
conventions, contracts and non-obvious boundaries.

- **Depends on:** `phoenix_kit` `>= 3.15.0 and < 4.0.0` (Hex, patch-precise
  floor — see the comment in `mix.exs` and `test/core_pin_conformance_test.exs`),
  `phoenix_kit_ai` `~> 0.27` (hard dep; the AI-translate integration is
  duck-typed through `ai_translatables/0`), `phoenix_kit_entities` `~> 0.7`
  (hard dep; attribute sets and supplier fields report `:entities_disabled`
  rather than crash when the module is off or too old),
  `phoenix_kit_comments` `~> 0.5` (**test-only** dep — every call in `lib/` is
  guarded with `Code.ensure_loaded?/1` and `lib/` must keep compiling without
  the package). Non-kit deps: `phoenix_live_view`, `xlsx_reader`, `nimble_csv`,
  `saxy`, `ex_pdfium`, and `rustler` (optional, only for source builds of
  `mdex_native`).
- **Consumed by:** `phoenix_kit_ecommerce`, through the duck-typed catalogue
  extension slot (`PhoenixKitCatalogue.Extension` / `.Extensions`) — neither
  side declares a dependency on the other. A few siblings reference the module
  name behind `Code.ensure_loaded?/1` guards only.
- **Admin surface:** parent tab `:admin_catalogue` at `/admin/catalogues`, with
  subtabs All catalogues, Attributes, Import, Export, Events, PDFs,
  Translations, plus hidden form/detail tabs. Two kinds of plain HTTP route:
  the stateless `GET /admin/catalogues/export/download`, and the redirects
  from the module's old `/admin/catalogue` addresses.
- **Module key** `"catalogue"`; settings prefix `catalogue_`. The module's
  NAME is "Catalogues" everywhere a person reads it — `module_name/0`, the
  permission label, the sidebar parent, the header's section, page
  subtitles. A singular "Catalogue" means one catalogue, never the module.

## What this module does NOT do

- **No authorization in the context.** Mutating functions accept `actor_uuid`
  only for activity logging. Permission gating happens at the LiveView layer
  (`live_session :phoenix_kit_admin` on the `catalogue` key; the settings page
  also checks `catalogue.settings` itself — see Architecture).
- **Admin-only.** No public routes, JSON endpoints of its own, or webhook
  receivers. The plain HTTP routes — the stateless export download and the
  redirects from the module's old addresses — are both behind
  `:phoenix_kit_require_admin`. The export download also asks for the
  `catalogue` permission with the module enabled (core's
  `require_module_access/2`): the admin plug alone passes for any role that
  reaches the admin area, and the file carries every item with its prices. The
  one exception to "no JSON surface" is the shop API: nine `catalogue.*` tools
  (`api_tools/0`, `PhoenixKitCatalogue.API`) that core's API layer serves
  behind its own keys, scopes and rate limits; this module declares them and
  adds no route.
- **No per-item versioning.** Soft-delete (`status`) is the only history
  mechanism; the activity log is the audit trail.
- **No always-on background work.** Two jobs, both opt-in by config:
  `Workers.PdfExtractor` on Oban queue `:catalogue_pdf` (the host must configure
  that queue) and `Workers.TranslationSweepWorker` on queue `:default`
  (self-rescheduling; only seeds its chain when an operator enables the
  AI-translation sweep setting via `Web.Settings`). Everything else runs inline
  — imports via `start_async/1` from the LiveView, change propagation via
  PubSub.
- **Does not own supplier/manufacturer identity.** Those are CRM companies
  holding the `supplier` / `manufacturer` role; this module keeps only the
  per-item sourcing facts (cost, SKU, lead time) and resolves identity through
  `Catalogue.Suppliers`. Core's chain deliberately dropped the manufacturer and
  manufacturer-supplier foreign keys (core carries them as `:legacy_optional` in
  `ExpectedSchema`) — never re-add one, it would pin an item's manufacturer and
  both sides of the M:N graph back to a local row and undo the CRM federation.
- **Does not name an extension implementer.** Discovery is duck-typed via
  `PhoenixKit.ModuleRegistry`; an unregistered or disabled host must change
  nothing about how the item/category forms render.

## Commands

```bash
mix deps.get
createdb phoenix_kit_catalogue_test   # once; DB-backed tests are tagged :integration and auto-skip without it
mix test
mix precommit                # compile --warnings-as-errors + format + credo --strict + dialyzer; run before every commit
```

`phoenix_kit*` deps resolve from Hex. To run against a local checkout, export
`<APP>_PATH` (the dep's app name upper-cased plus `_PATH`); `pk_dep/3` in
`mix.exs` swaps the Hex pin for a `path:` dep at resolve time. Unset means the
Hex pin, so `mix hex.publish` is unaffected. Run `mix deps.get` with the var
exported before the first `mix test` (a stale lock aborts on the optional
`igniter` dep), and never commit a hand-edited `path:` tuple.

```bash
PHOENIX_KIT_PATH=../phoenix_kit mix deps.get && PHOENIX_KIT_PATH=../phoenix_kit mix test
PHOENIX_KIT_AI_PATH=../phoenix_kit_ai mix test
PHOENIX_KIT_ENTITIES_PATH=../phoenix_kit_entities mix test
PHOENIX_KIT_COMMENTS_PATH=../phoenix_kit_comments mix test
```

⚠️ **`dialyzer` does not notice a recompiled dep.** The PLT is built with
`check_plt: false`, so after core changes underneath (a `<APP>_PATH` run while
that repo is being worked on) dialyzer keeps answering from the old core and
reports `call_to_missing` for functions that plainly exist — the code
compiles and the suite passes, so the only wrong thing is dialyzer. Clear the
PLT and let it rebuild:

```bash
rm -f _build/dev/dialyxir_*.plt _build/dev/dialyxir_*.plt.hash
PHOENIX_KIT_PATH=../phoenix_kit mix precommit
```

Repo-local aliases:

- `mix quality` — `format` + `credo --strict` + `dialyzer` (applies formatting).
  Note the formatter is version-sensitive: Elixir 1.18 and 1.19 indent a wrapped
  `, do:` continuation differently, so a clause head too long to keep its
  `, do:` on one line flip-flops between contributors and breaks `quality.ci`
  for whoever runs the other version. Write those clauses as a `do` block.
- `mix quality.ci` — `format --check-formatted` + `credo --strict` + `dialyzer`: it CHECKS formatting rather than applying it, so run `mix format` first.

## Conventions

- **Module key** `"catalogue"` everywhere (`module_key/0`, settings keys); admin
  tab IDs are `:admin_catalogue` (parent) and `:admin_catalogue_*` (subtabs).
  URL segments use hyphens, never underscores.
- **Paths** — never hardcode URLs. Use `PhoenixKitCatalogue.Paths` helpers,
  which wrap `PhoenixKit.Utils.Routes.path/1` for prefix/locale handling.
- **Routing** — admin pages come from `admin_tabs/0` (each tab carries its
  `live_view:`); `route_module/0` → `Web.Routes` adds only the stateless
  export-download GET and the old-address redirects, declared in both
  `admin_routes/0` and `admin_locale_routes/0`. PhoenixKit injects both into its own
  `live_session :phoenix_kit_admin` / router — never hand-register plugin routes
  in a host router (loses the admin layout, crashes cross-session navigation).
  In `admin_tabs/0`, declare static paths **before** wildcard `:uuid` paths, and
  use `match:` to control sidebar highlighting.
- **Single public context** — all business logic goes through
  `PhoenixKitCatalogue.Catalogue`. `catalogue.ex` is the facade: its moduledoc
  and `defdelegate`s, nothing else — implementation lives in `Catalogue.*`
  (`Catalogues`, `Categories`, `Folders`, `Items`, `Rules`, `SmartPricing`,
  `Search`, `Tree`, `Slugs`, `Manufacturers`, `Suppliers`, `Links`,
  `ItemSupplierInfos`, `Counts`, `Translations`, `Duplication`,
  `AttributeSets`, `SupplierFields`, `SupplierComments`, `SupplierContacts`,
  `CrmLink`, `Dependencies`, `AiNotes`, `Units`, `PdfLibrary`, `PdfEngines`,
  `PubSub`, `ActivityLog`, `Trash`, `Attributes`, `BrowseState`,
  `DeleteGuards`, `ItemPaging`, `RefLookup`, `Shared`, `Helpers`). A new public function goes
  in its section module with its `@doc` and `@spec`, plus a `defdelegate` in
  the facade. A section calls
  another section's public function through the facade, and a private helper
  a second section needs moves to `Catalogue.Shared` (`@doc false`) rather
  than being copied. LiveViews and external consumers never call a submodule
  directly.
- **LiveViews `use Phoenix.LiveView` directly** — no `use PhoenixKitWeb,
  :live_view` in this standalone package. Four LVs layer
  `use PhoenixKitWeb.Live.UrlState` on top for URL-backed state; the export
  and old-address controllers are the two `use PhoenixKitWeb, :controller`.
- **Most admin LVs self-wrap the layout.** Core auto-applies its admin chrome
  via `socket.private[:live_layout]`; a view that needs to push its own
  title/subtitle into the global admin header opts out with an `on_mount` that
  resets `live_layout` to `{PhoenixKitWeb.Layouts, :app}` and renders inside
  `<PhoenixKitWeb.Components.LayoutWrapper.app_layout>`. Match the surrounding
  file rather than mixing the two styles in one view.
- **Errors API** — context failures return plain atoms, tagged tuples, or
  changesets; the UI boundary translates via `Errors.message/1` (gettext). A new
  error atom requires a `message/1` clause plus a pin in `test/errors_test.exs`.
- **Activity logging** — every mutating context function takes `opts` with
  `actor_uuid:` and logs via `Catalogue.ActivityLog`, which logs only on the
  `{:ok, _}` branch and must never crash the operation. LiveViews obtain the
  actor via `actor_opts/1` from `Web.Helpers` (core's `PhoenixKitWeb.Actor`:
  the scope first, then the bare current user). `test/activity_logging_test.exs`
  pins one test per action atom — extend it for new actions.
- **PubSub** — mutations broadcast `{:catalogue_data_changed, kind, uuid,
  parent_catalogue_uuid}` on the `"phoenix_kit_catalogue"` topic via
  `Catalogue.PubSub` (the 4th element is the owning catalogue's uuid for
  `:catalogue`/`:category`/`:item`, `nil` for module-global kinds). The
  same topic also carries `{:catalogue_card_refresh, …}` (6-tuple),
  `{:catalogue_view_sort_changed, scope, by, dir, from}`,
  `{:catalogue_category_reorder, catalogue_uuid, moved_id, status, from}`
  and `{:catalogue_bulk_change, catalogue_uuid, kind, uuids, from}` — a
  subscriber that pattern-matches only the first shape needs a catch-all
  `handle_info/2` clause or it crashes on another admin's reorder.
- **Multilang forms** — name/description go through PhoenixKit `Multilang`. Form
  LVs use `to_form(changeset)` plus a private `assign_changeset/2` (assigns both
  `:changeset` and `:form`) with component-style `<.input field={@form[:x]}>`.
  Only translatable fields render inside `<.multilang_fields_wrapper>`.
  `import_live.ex` is a deliberate exception (runtime-constructed field names).
- **`enabled?/0` must rescue everything** *and* `catch :exit`, returning `false`
  — the DB may be unavailable at boot, and a sandbox owner can exit mid-checkout
  before `rescue` is reached.
- **UUIDv7 primary keys** on every entity schema, and every table-backed schema
  carries `use PhoenixKit.SchemaPrefix` (pinned by
  `test/schema_prefix_conformance_test.exs`). The content-addressed PDF
  cache/join tables are the only PK exception.
- **Soft-delete via `status`** for catalogues/categories/items (`"deleted"`);
  PDFs use `"active" | "trashed"`; manufacturers and suppliers are hard-delete
  only. A trash or restore path goes through the provenance helpers in
  `Catalogue.Trash`: stamp only live rows with `stamp_trashed/4` /
  `stamp_trashed_self/2`, restore with `restore_trashed/3` filtered by the
  stamp's root, and take `lock_catalogue!/1` before reading what it decides
  on. Skipping the stamp brings back resurrection of rows trashed on their
  own; skipping the lock brings back live items under a trashed category.
  Plain `update_*` calls never move a row into or out of `"deleted"`.
- **Gettext** — the module has its own backend, `PhoenixKitCatalogue.Gettext`;
  use it, not `PhoenixKitWeb.Gettext`, for new strings. Three rules, because the
  catalogues are not machine-generated:
  - `priv/gettext/default.pot` is **hand-maintained**. Add new msgids by hand to
    `default.pot` and to every locale under `priv/gettext/`, and pin them in
    `test/gettext_test.exs`.
  - **Never regenerate the `.pot` from scratch**, and never run
    `mix gettext.merge` against a regenerated one. Almost every string uses the
    runtime call `Gettext.gettext(PhoenixKitCatalogue.Gettext, "…")`, which the
    extractor cannot see, so a from-scratch extraction keeps only a small
    fraction of the file and a following merge deletes the rest from every
    `.po`.
  - The runtime form is **not** extracted from inside a HEEx attribute
    interpolation (`title={Gettext.gettext(…)}`) even in a module carrying
    `use Gettext` — use the macro form there.

  Details: `dev_docs/guides/2026-09-08-gettext-catalogue.md`.
- **Tailwind** — `css_sources/0` returns `[:phoenix_kit_catalogue]` so the
  host's `app.css` scans this module's templates.
- **JS hooks** — shared hooks (RowMenu, SortableGrid, InfiniteScroll, …) come
  from core's `window.PhoenixKitHooks`. This module also ships two of its own,
  `CatalogueTreeDnD` and `ViewPref`, in
  `priv/static/assets/phoenix_kit_catalogue.js`, declared by `js_sources/0`
  under the global `PhoenixKitCatalogueHooks`; a host that skips the
  `:phoenix_kit_js_sources` compiler entry loses tree drag-and-drop and
  view-preference persistence with `unknown hook found for "…"`, and — with
  no error at all — the declarative handlers the same file installs (see
  Content-Security-Policy): a broken thumbnail stays a broken-image icon and
  a quantity field no longer clears its zero on focus. A hook must reach
  the LiveSocket at construction, so **never register one from an inline
  `<script>`**: morphdom does not execute an inserted script
  tag, so it works on a hard load and silently does nothing on a LiveView
  navigation. The item picker, the item-selector modal and the browse
  component instead use colocated hooks (`Phoenix.LiveView.ColocatedHook`),
  which the host reaches via
  `phoenix-colocated/phoenix_kit_catalogue`; that import only exists because
  `mix.exs` prepends the `:phoenix_live_view` compiler, which must run before
  `:elixir` to attach at all.

### Landmines

- A `<select phx-change=…>` outside a `<form>` never reaches the server. Wrap it
  in a form, and drive it in tests via `render_change` through the form. Where a
  form is not available (the host may already own one, and the input's `input`
  events would then fire the host's `phx-change` too), the other way out is the
  component's own hook: `ItemPicker` debounces and pushes `query_change` itself
  and `stopPropagation`s the input's `input`/`change`. Tests then drive it with
  `render_hook("query_change", …)`, never `render_change`.
- For a change event the LiveView client reads `phx-value-*` from the FORM
  element, never from the field, and a field's own `phx-change` sends only the
  values under that field's name. So a per-row field inside a shared form names
  its row in the command (`JS.push(event, value: %{uuid: …})`) and has a name of
  its own (`thing[uuid]`); with a shared name the last row's value wins. A test
  that calls `render_change(view, event, params)` with hand-written params
  cannot see either mistake: go through `element/2`, and assert the rendered
  `phx-change` and `name`.
- A dropdown that a scrolling or `overflow-hidden` ancestor can clip belongs in
  the top layer, not under a `z-50`: render it as a `popover` anchored with
  `Browse.popover_anchor/1` (`anchor-name` on the trigger, `position-anchor` +
  `position-try-fallbacks: flip-block` + `position-visibility: anchors-visible`
  on the list). A browser picks a popover's position option when it OPENS, not
  when its anchor scrolls, so an open list that no longer fits has to be
  re-opened (`hidePopover()` then `showPopover()`) — both `ItemPicker` and
  `Browse.column_toggle/1` do that from a scroll/resize handler.
- A client-side echo of a stale param can freeze a derived field (a slug that
  stops following the name). Keep derived-field ownership in server assigns and
  test with stale params.
- Component preferences persisted against a record must be re-read at component
  init — the host LiveView's assign snapshot goes stale, and a fresh-mount test
  cannot see the bug.
- `PhoenixKitWeb.Live.UrlState` params are auto-assigned *before*
  `handle_url_state`, so a "did it change?" check against them never fires; keep
  `prior_*` trackers.
- `<style>{@css}</style>` in HEEx ships the literal text — use `<%= raw %>`.
- A key read from the URL (a path `:uuid`, `?category=`, `?folder=`) goes
  through the context's getters, which answer "not found" for a string that
  is not a UUID. A raw `repo().get` or a `where: x.uuid == ^param` on it
  raises `Ecto.Query.CastError` instead — and in a UrlState LiveView, which
  loads only once connected, that is a page that renders, crashes, reloads
  and crashes again: an endless spinner, not an error page.
- `Oban.Job` has no schema prefix, and an install made with `--prefix` keeps
  `oban_jobs` in its own schema. Read the table through
  `Oban.Repo.<fun>(Oban.config(), query)`, never `repo()`: a plain read finds
  another table or none, and a check that fails open then stops working with
  no error. `Oban.insert/1` already applies the prefix.

## Architecture

```
lib/phoenix_kit_catalogue.ex          PhoenixKit.Module implementation (tabs, callbacks, children/0)
lib/phoenix_kit_catalogue/
  catalogue.ex                        the single public context — moduledoc + defdelegates only
  catalogue/                          its implementation, one module per section:
    catalogues.ex  categories.ex      catalogue / category CRUD, moves, trash, positions
    folders.ex  items.ex              folder tree; item CRUD, listing, bulk actions, pricing
    trash.ex                          trash provenance stamps + the per-catalogue lock
    shared.ex                         helpers several sections call (activity log, level positions, slugs)
    …                                 Rules, SmartPricing, Search, Tree, Slugs, AttributeSets,
                                      SupplierFields, SupplierComments, CrmLink, PdfLibrary,
                                      PdfEngines, PubSub, ActivityLog, Duplication, Helpers, …
  schemas/                            20 Ecto schemas, one per phoenix_kit_cat_* table
  migrations.ex                       module-owned versioned chain
  paths.ex  errors.ex  metadata.ex  attachments.ex
  api.ex  api/                        shop API tools and reference resolution (api_tools/0)
  extension.ex  extensions.ex         the duck-typed item/category form extension slot
  import/  export/  pro100/           source + destination registries
  ai_translatable*.ex  ai_prompt.ex   phoenix_kit_ai integration
  workers/                            PdfExtractor, TranslationSweepWorker
  web/                                LiveViews, components, table stack, ExportController
lib/mix/tasks/                        phoenix_kit_catalogue.audit_supplier_refs
```

Schemas (all `@primary_key {:uuid, UUIDv7, autogenerate: true}`):

- `Catalogue` — top-level grouping. `kind: "standard" | "smart"`,
  catalogue-wide `markup_percentage` / `discount_percentage`, status
  active/archived/deleted. Optional `folder_uuid` files it under a `Folder`.
- `Folder` — module-global, self-nesting tree for organizing catalogues on the
  admin index (unrelated to media folders). New deletes are empty-only and
  permanent (`delete_empty_folder/2`); `trash_folder/2` remains for legacy rows
  and `permanently_delete_folder/2` is the promote-contents escape hatch for
  those.
- `Category` — belongs to a catalogue; self-nests via nullable `parent_uuid`;
  position scoped to siblings `(catalogue_uuid, parent_uuid)`.
- `Item` — belongs **directly to a catalogue** (`catalogue_uuid` required) with
  optional `category_uuid`. Nullable per-item markup/discount overrides: `NULL`
  inherits the catalogue value, any Decimal (**including `0`**) overrides.
  Optional numeric size in mm (`length_mm`, `width_mm`, `thickness_mm`),
  stored as given — never sorted or swapped, their order is the host's to
  define — with `area_m2` / `volume_m3` as Postgres generated columns
  (read-only in the schema), and a nominal `pack_size` in base units. The
  changeset refuses what its `numeric` column would not keep exactly
  (`Item.validate_column_digits/2`: a size under 10⁷ mm with at most 3
  decimals, a pack under 10¹⁰ with at most 4; the supplier row's
  `unit_cost`, `min_order_qty` and `pack_size` too) — Postgres would raise
  on the first and silently round the second.
- `ItemSupplierInfo` — per-item supplier purchase info (cost, currency, lead
  time, primary flag). `cost_unit` says what `unit_cost` is for (`nil` = the
  item's base unit) and `pack_size` is the supplier's own pack (`nil` = the
  item's); a field added here must also be carried by `revise_unit_cost/3`'s
  successor row and `Duplication`'s `@supplier_fields`. `supplier_uuid` is a
  soft reference (no FK) so suppliers can come from other PhoenixKit modules.
- `Manufacturer`, `Supplier`, `ManufacturerSupplier` (M:N join) — hard-delete
  only.
- `CatalogueRule` — smart-catalogue rule row, `UNIQUE(item_uuid,
  referenced_catalogue_uuid)`.
- `ItemDependency` — one line of what an item needs: exactly one target
  catalogue, category or item (a `num_nonnulls` CHECK), a positive
  `quantity`, an optional `note`. Every reference is a foreign key with
  `ON DELETE CASCADE`. The table accepts the same target twice; the item
  form never offers a listed target, nor anything under a listed
  catalogue or category.
- Attribute schemas: `AttributeGroup`, `Attribute`, `AttributeValue`,
  `ItemAttributeGroup`, `ItemAttributeSet`.
- PDF library tables (`Pdf`, `PdfExtraction`, `PdfPage`, `PdfPageContent`) layer
  on core `phoenix_kit_files`; their cache/join tables use content-derived
  primary keys, not UUIDv7.

Key invariants to preserve:

- `create_item` / `update_item` derive `catalogue_uuid` from `category_uuid`, so
  an item's category and catalogue can never drift; an empty-string
  `category_uuid` normalizes to `nil`. Callers passing `skip_derive: true`
  (the importers) are checked against the category's catalogue under the same
  `FOR SHARE` read and get a changeset error on a mismatch.
- **`Search.search_items/2` lists internal categories' items unless asked.** The
  admin pages share it, so `exclude_internal: true` is opt-in; anything a
  non-admin user browses must pass it (the three embeddable components do,
  through `Browse.put_internal_rule/2`).
- **A restore undoes exactly the trash that produced a row's state.** Catalogue
  and category restores revive only rows stamped with their root (plus, for a
  catalogue, deleted rows with no stamp), each to its recorded status; rows
  trashed on their own stay trashed. `restore_item` still uncategorizes when
  its category stays trashed, and `:uncategorize` / `{:move_to, _}` trash
  dispositions are not undone. No live item ever sits in a trashed category.
- Smart-catalogue rules may only reference `kind: "standard"` catalogues (guard
  in `Rules.build_rule_changeset/2`). Smart items do not use
  `base_price`/markup/discount — the fee lives in `default_value` /
  `default_unit` plus rules, and `Catalogue.evaluate_smart_rules/2`
  (`Catalogue.SmartPricing`) is the canonical evaluator consumers call rather
  than reimplementing the math.
- Tree/position semantics (orphan promotion, cycle guards, sibling-scoped swap)
  live in `Catalogue.Categories`, `Catalogue.Folders` and `Catalogue.Tree` —
  reuse them, never hand-write recursive queries in LiveViews.

Settings keys (`PhoenixKit.Settings`). Every key a person can change is on
Settings → Catalogues (`Web.SettingsLive`), read and written through
`Web.Settings`, except those noted. A write a person makes passes
`actor_uuid:` and `source: "settings"`, or core's settings history files it
under "system":

| key | type | note |
|---|---|---|
| `catalogue_enabled` | bool | module enable flag — Admin → Modules owns it, not the settings page |
| `catalogue_row_context_menu_enabled` | bool | default `true`; right-click a list row for its `⋮` menu |
| `catalogue_item_seo_fields_visible` | bool | default `false`; shows the item form's URL slug and SEO fields (hidden, their values are still carried through a save) |
| `catalogue_translation_sweep_enabled` | bool | default `false`; seeds the worker chain |
| `catalogue_translation_sweep_interval_minutes` | int | default `60` |
| `catalogue_translation_sweep_langs` | json | `%{"codes" => [...]}`; a bare list is rejected by the `:map` column |
| `catalogue_translation_sweep_max_per_run` | int | default `200`; despite the name, the most catalogue translation jobs queued at once — a tick tops up to it |
| `catalogue_sort_catalogues` / `catalogue_sort_detail_items` / `catalogue_sort_detail_categories` | string | the module-global shared sort per scope (`"<column>:<asc\|desc>"`), written by the admin sort selectors and read by the popup and widgets — not on the settings page. Core keeps every changed setting value as a permanent activity entry, so `ViewConfig.save_global_sort/4` writes only a changed sort and names the admin |
| `catalogue_media_folder_uuid` / `catalogue_pdf_media_folder_uuid` | string | the `Catalogues` and `Catalogues/PDF` media folders the default layout created (`MediaFolders`), kept by uuid so a person may rename or move them — not on the settings page |

Not a Settings key: per-user table/view preferences are core's
`PhoenixKit.Users.ViewPrefs` rows (`Web.ViewConfig`) — `catalogue.<scope>` for a
table's columns, sort and filters, `catalogue` for the module-wide view and the
item selector's choices. A save writes only the fields it changed; never keep
them in `custom_fields` (a whole-map write from a page's copy of the user drops
what another tab saved).

Permissions (`permission_metadata/0`): the base key `"catalogue"` opens and
edits every catalogue, including import, export, trash and permanent delete.
One sub-permission, `"catalogue.settings"`, opens Settings → Catalogues — the
AI translation sweep and the list and item-form preferences, which act for the
whole site. `Web.SettingsLive` checks it (`PhoenixKitCatalogue.can_change_settings?/1`,
i.e. `Scope.can?/2`) at mount and in every write event against the socket's
current scope; the settings tab carries it too, so core refuses the mount and
hides the entry, but the page does not rely on that. `migrate_legacy/0` grants
it once to every role holding the base key (flag
`catalogue_settings_backfilled`, set only after every grant succeeded; the
holders are read with a query that raises, never core's error-swallowing
lookups), so a role granted `catalogue` later gets the narrow meaning. Tests
that mount the page use `LiveCase.with_permissions/2` and
`register_catalogue_module/0` (`Scope.can?/2` asks the module registry).
The AI-translate modal's events (`ai_translate_lang` enqueues jobs) are handled
by `phoenix_kit_ai`'s `AITranslate.Embed` hook, which checks no permission:
every form using it declares `on_mount(PhoenixKitCatalogue.Web.AITranslateGate)`
BEFORE `use ...AITranslate.Embed` (hooks run in attach order), which halts those
events when the socket's current scope lacks `catalogue`. A new form with the
modal does the same.
PubSub topic: `"phoenix_kit_catalogue"`.

## Database & migrations

Owns a versioned chain: `PhoenixKitCatalogue.Migrations` via
`migration_module/0`, marker `pkc_schema:<N>` as a `COMMENT ON TABLE
phoenix_kit_cat_catalogues`, currently V8. `mix phoenix_kit.update` applies it
in hosts; tests replay `up_statements/2` directly through the repo (`up/1` uses
`execute/1`, which only works inside an `Ecto.Migration` run).

- **V1 is purely ADOPTIVE.** All eighteen `phoenix_kit_cat_*` tables already
  exist on live installs, created by core's chain and reshaped by later core
  versions, so V1 changes no shape and only stamps the marker. Never edit it.
- **A new column means a new chain version here (V2+), not a core
  migration,** and no core release. Core no longer checks these tables: every
  core the floor admits filters module-owned tables
  (`PhoenixKit.Migrations.ModuleOwnedTables`) out of its own `ExpectedSchema`,
  so `mix phoenix_kit.doctor` and `repair` check them against this module's
  manifest only (`expected_schema.ex`, regenerated after any change to the
  chain — see below). That
  holds for a change to an adopted object too — a key, a constraint, a column
  type — not only for an added column or table. The V2–V5 sections of the
  migrations moduledoc still argue "outside the resolver's reach": that was
  the reason when they were written, under a core that audited these tables.
- **The version is read through core's `ModuleChain`**, which raises
  `UnreadableError` when the database cannot be read and never answers `0`
  for it: `0` means "not installed", and `mix phoenix_kit.update` answers that
  with a migration from V1. Do not rescue it into a number, except where a `0`
  only refuses (`API.Common.ensure_schema/1`).
- Statements stay idempotent (`CREATE TABLE IF NOT EXISTS`, guarded
  `DO $$ … pg_constraint … $$`). The chain replays every version on each run,
  so a one-time data copy (V3: the old `custom_fields` view configs into core's
  view preferences) guards on a settings row it writes once done
  (`catalogue_view_prefs_copied_at`), not on the version marker, or a
  replay would redo it over what users changed since. Adoption is a presence check only: it cannot
  repair a table whose columns drifted, which is why the core pin floor exists —
  core's chain always runs first, so every adopted table is at core's current
  shape by the time this one runs.
- **`down/1` drops nothing.** It unstamps the marker and nothing else. The
  ownership test scans every statement the module can emit and refuses `DROP` /
  `TRUNCATE` / `DELETE` outside three carve-outs: the FK drops transcribed from
  core's dump, `DROP TRIGGER IF EXISTS` before a recreate, and a slug
  projection's own sync function deleting only projection rows it is about to
  re-insert.
- **V5 is the shop API's `external_id` uniqueness**: two partial unique expression
  indexes (`phoenix_kit_cat_items_external_id_uniq`,
  `phoenix_kit_cat_categories_external_id_uniq`) on `(catalogue_uuid,
  data -> 'api' ->> 'external_id')` for live rows that have an id. A trashed row
  frees its id; the changesets map the index to an error on `:data`; a restore
  that would collide answers `{:error, :external_id_taken}`
  (`Catalogue.Trash.guard_external_id/1`; inside a caller's own transaction the
  Postgrex error is re-raised instead, the transaction being aborted by then),
  and a copy drops the id (`Duplication.copy_data/3`).
- **V6 is internal categories, notes for AI and item dependencies**:
  `internal boolean NOT NULL DEFAULT false` on categories, a nullable
  `ai_notes text` on catalogues, categories and items, and the
  `phoenix_kit_cat_item_dependencies` table. None of it is declared in core's
  manifest.
- **V7 is numeric dimensions and unit conversions**: `length_mm`,
  `width_mm`, `thickness_mm` (`numeric(10,3)`, each `> 0`, no CHECK relating
  one to another) and `pack_size` on items; `area_m2` / `volume_m3` as
  `GENERATED ALWAYS … STORED` columns that multiply by a constant and never
  divide, so `numeric` stays exact; `cost_unit` and `pack_size` on supplier
  info; one index, `(catalogue_uuid, thickness_mm)`. None of it is declared
  in core's manifest. Core's manifest generator and `mix phoenix_kit.repair`
  treat a generated column's expression as a default, so repair cannot
  restore a dropped `area_m2` / `volume_m3` (see the migrations moduledoc);
  leave `expected_schema.ex` as generated.
- **V8 is supplier contacts**: the `phoenix_kit_cat_supplier_contacts` table
  (kind person/phone/email/url/address/other, value, label, `is_primary` —
  at most one per supplier and kind, a partial unique index — and a cascading
  FK to the supplier), plus a backfill turning each supplier's non-blank
  `contact_info` into one primary contact. The backfill only touches a
  supplier with no contact rows, so a replay is harmless. Its kind guess is a
  SQL `CASE` that mirrors `SupplierContact.classify/1` — change both or
  neither.
- After any change to the chain, regenerate `expected_schema.ex` from the
  core checkout (the command is in the file's header; it needs `PGDATABASE`,
  and works in a scratch schema it drops), or
  `test/integration/expected_schema_test.exs` fails.
- UUIDv7 PKs and `use PhoenixKit.SchemaPrefix` on every table-backed schema.

## Content-Security-Policy

The module works under a host policy like `script-src 'self' 'nonce-…'`
(core's `guides/content-security-policy.md`). Rules:

- **No inline event handlers** (`onclick=`, `onerror=`, `onfocus=` …), in
  markup or in HTML the JS builds: no nonce covers an attribute. Use a `phx-`
  binding, a hook, or name the behaviour with a `data-pkc-*` attribute handled
  by a delegated listener in `priv/static/assets/phoenix_kit_catalogue.js`
  ("DECLARATIVE HANDLERS": `data-pkc-img-error="hide"`, `data-pkc-zero-clear`).
  The module's own attributes, not core's `data-pk-*`: the module's
  components must not depend on how core's listeners evolve. Core has
  supported CSP since 3.10.0, below the floor, so core's own components this
  module renders (`<.input>`, `<.preview_card>`) are CSP-clean on every
  admitted core.
- **No inline `<script>` / `<style>` without the host's nonce.** There is none
  today (a `Phoenix.LiveView.ColocatedHook` script is compiled out of the
  template). A new one takes `nonce={PhoenixKitWeb.CSP.nonce(:script)}` (or
  `:style`), present on every core the floor admits; `nil`, the
  value without a host nonce, renders no attribute.
  A `<style>` created from JS is stamped first with
  `window.PhoenixKitInternals.adoptStyle(el)` when that exists.
- `test/web/csp_inline_tags_test.exs` enforces both over `lib/` and the JS
  file. The vendored pdf.js viewer (`priv/static/pdfjs/`) is third-party and
  not scanned; inline `style="…"` attributes are not covered either.
- **A PDF slide of the product card is an `<object>`** (core's
  `<.preview_card>` from 3.12.0; iOS draws a framed PDF as a picture of its
  first page). A host policy needs `object-src 'self'`, which
  `default-src 'self'` covers; under `object-src 'none'` the slide shows its
  file tile and Open link only.

## Testing

- Test DB `phoenix_kit_catalogue_test`. `config/test.exs` sets
  `config :phoenix_kit, repo: PhoenixKitCatalogue.Test.Repo` — without it every
  DB call through `PhoenixKit.RepoHelper` crashes.
- Unit tests run with no Postgres; DB-backed tests (via `DataCase` / `LiveCase`)
  are tagged `:integration` and excluded automatically when the database is
  missing or unreachable.
- `test/test_helper.exs` builds the schema with
  `PhoenixKit.Migration.ensure_current/2`, then replays this module's own chain
  via `Migrations.up_statements/2` when `migrated_version_runtime/1` is behind.
  Do **not** replace `ensure_current/2` with
  `Ecto.Migrator.run([{0, PhoenixKit.Migration}])` — that pattern caches version
  `0` in `schema_migrations` and silently stops applying core migrations added
  later. Mix compiles `test/support` via `elixirc_paths(:test)`. Requiring those
  files again in the helper redefines each module. The helper pins the URL
  prefix and starts the test
  Endpoint, `PhoenixKit.PubSub`, `PhoenixKit.PubSub.Manager` and
  `PhoenixKit.TaskSupervisor`.
- Test support: `test/support/data_case.ex`, `live_case.ex` (Test.Endpoint plus
  a router scoped at `/en/admin/catalogues`), `activity_log_assertions.ex`,
  `test_repo.ex`, `test_router.ex`, `test_layouts.ex`.
- `test/fixtures/item_form_no_ext.html` is the whole edit page of an item,
  core's admin chrome included, so a core release that changes its markup
  fails `test/web/extension_slot_test.exs` (and only under `mix test`:
  `mix precommit` runs no tests). Read the diff first; when only core's
  chrome moved, rewrite it with
  `PKC_UPDATE_SNAPSHOT=1 mix test test/web/extension_slot_test.exs`. Tests
  that read core's markup (`header_trail_test.exs`, `product_card_test.exs`)
  match on ids and attributes, not on core's class lists.
- The test helper makes the test site multilingual with the locale prefix
  kept (`Languages.enable_system/0` +
  `set_default_language_no_prefix(false)`): core leaves the locale segment out
  of an admin path on a single-language site, and the suite's expectations
  are the `/en/admin/...` shape. `Test.Router` serves both prefixes in one
  live session, so a patch between them stays on the same view.
- `PGUSER` / `PGPASSWORD` / `PGHOST` are honoured. `PGDATABASE` and `PGPOOL`
  override the database name and pool size, so the suite can point at a database
  it does not own and cannot `CREATEDB` for itself, e.g.
  `PGDATABASE=migration_test_db PGPOOL=6 mix test`.
- **Caution:** if `PGDATABASE` points at a database other modules also use, do
  not combine it with `PHOENIX_KIT_PATH=../phoenix_kit` — `ensure_current/2`
  would run *that* core's migration chain against the shared database, moving
  its schema for every module pointed at the same `PGDATABASE`.

## Feature notes

Pointers, not docs — the moduledocs are the contract.

- **The admin header's trail never loses a level.** Every page under the
  module hands core `page_section` = `Catalogues` (linking to the landing
  page; the settings page says `Settings`), `page_crumbs` = every level
  above the page — the catalogue, the category chain — and `page_title` =
  the page alone (`New item`), never a dash-joined trail. **An edit page is
  titled by its record** (`HeaderTrail.assign_edit/4`): the bar ends in the
  record's name (`page_heading`), with no "Edit" word and no record crumb
  before it, and the browser tab reads `Edit <name>` (`page_title`). The
  name links to the record's own page where it has one (`page_heading_path`:
  a catalogue's or a category's level page; an item and an attribute group
  have none), which is why the crumbs of a category's edit page stop at its
  parent. A form that calls `app_layout` itself passes
  `page_heading={assigns[:page_heading]}` and `page_heading_path` on, and
  assigns the header again after a save, which may have renamed or moved the
  record; core clears `page_heading` on every `handle_params/3` after the
  first, so a page that patches assigns it there. The bar knows
  `page_heading` from core 3.12.0, which every core the floor admits
  has. The detail page builds its crumbs in `LevelSwitchers` from what it loaded; forms and the
  PDF page take theirs from `Web.HeaderTrail`. The rules and per-page shapes
  are core's `dev_docs/guides/2026-09-25-admin-header-trail.md`; the pages
  are pinned in `test/web/header_trail_test.exs`.
- **Settings overview** — core's `/admin/settings` lists Settings →
  Catalogues and searches it by the settings tab's `metadata`
  (`settings_tabs/0`: a `description`, untranslated `keywords`, and `search`
  groups). The description, group labels and items are msgids of this
  module's catalogue, and the groups and items must be strings the page
  shows; a new section or switch on the page is added there too
  (`test/web/settings_live_test.exs` holds the two together).
- **List chrome** — the top of a list page is one toolbar row: search and
  Filters left, View options and the create buttons right. Whatever tunes a
  list lives in one of those two pop-ups, never loose on the row —
  `Components.search_filters/1` holds what narrows WHICH rows show,
  `view_options/1` how they show (sort, layout, Columns, Reorder all). A
  control inside a pop-up that opens a dialog pushes its event through
  `push_closing/2`, or the pop-up is still open behind the dialog. A level
  that lists categories and items has one sort for both (`sort_level`). A
  selection's action bar docks under its list (`bulk_dock_class/0`), so no row
  is kept on the page for it to take the place of. Pinned by
  `test/web/list_chrome_test.exs`.
- **Column fitting** — list tables pass `Components.table_fit/0` and give each
  header cell a `column_priority/1`; core then drops the least important
  columns when the table does not fit. Columns hide by position, so every
  body row must have the header's cells in the header's order — the same test
  counts them. A new column id needs a clause in `column_priority/1`.
- **Old addresses redirect** — the pages answer at `/admin/catalogues` and
  `/admin/settings/catalogues`; the singular forms redirect there, path and
  query intact (`Web.LegacyPathController`). Keep the redirect: sibling
  modules and stored links still use the old form.
- **Right-click a row** — a row or card flagged `data-row-menu-context` opens
  the `⋮` menu rendered inside it at the pointer (core's `RowMenu` hook; see
  `TableRowMenu`'s "Right-click" section). Every file that renders a
  `table_row_menu` either flags its rows or is named in
  `test/web/row_context_menu_test.exs`'s `@unflagged` with a reason. The flag
  is read once per mount (`@row_context_menu`) and threaded down; the
  Settings → Catalogues switch turns it off by omitting the attribute.
- **Trash and restore** — provenance stamps in `data["_trash"]`, the
  per-catalogue advisory lock, what a restore does and does not undo, what a
  Deleted tab lists and counts (a trashed category is one closed unit, and a
  trashed card counts what its Restore brings back), and how to add a path
  without breaking the randomized combination test:
  `dev_docs/guides/2026-09-14-trash-and-restore.md`.
- **Shop API tools** — the handlers (`API.ListProducts`, `GetProducts`,
  `CreateProducts`, `UpdateProducts`, `SetTranslations`, `DeleteProducts`,
  `ListCategories`, `UpsertCategories`, `DeleteCategories`; each `call/2`) run
  after core has checked the key, its scope, its owner's `catalogue` permission
  and the input schema.
  Rules: write only through the `Catalogue` facade, with `API.Common.write_opts/3`
  (key owner as actor, `mode: "auto"`, `via` metadata: core's `ctx.via` for a
  live session — `"session"`, `"agent"`, … — else `"api"`); never accept
  `base_price`, markup, discount or raw `data` (the conformance test walks every
  schema); write `data` only through `:data_owned_paths`; answer a batch per row
  and never stop at a bad one; support `ctx.dry_run?` with a preview and a
  fingerprint. A reference is `{id}`, `{sku}` or `{external_id}`
  (`API.resolve_refs/2`, shared with the sibling modules). The API layer is the
  one place besides the facade that calls `Catalogue.Slugs` and
  `Catalogue.Translations` directly (the handler builds the slug changeset
  itself), and `Catalogue.RefLookup` through the facade only.
  `catalogue.delete_products` and `catalogue.delete_categories` are
  `danger: :always` and trash, never hard-delete: they must only ever run under
  a core that enforces the confirmation gate. A category goes with its subtree
  (`items: :cascade`, the admin's default), and the dry run of an always-confirm
  tool carries `requires_confirmation: true` (`Common.preview/2`). `API.Gate`
  keeps those tools out of the registry on a core that lacks the gate — no
  core the pin admits does since the floor reached 3.5.0, so it is a
  fail-closed safety net now, not a version switch. The
  `phoenix_kit` floor in `mix.exs` is 3.15.0, which includes the shop API
  (`PhoenixKit.API.Tool`, `Activity.log_many/2`, both since 3.5.0); a newer
  API need raises it again.
  `update_products` refuses a sku another live item of the catalogue holds
  (`sku_taken`; no DB index backs it).
  Guide: `dev_docs/guides/2026-10-13-api-tools.md`; tests: `test/phoenix_kit_catalogue/api/`,
  through `Test.ApiCase`.
- **Moves and copies** — a move lands only in a live catalogue (and
  live category) of the same kind — standard and smart items price
  differently — and tells both catalogues. Duplicate (`Catalogue.Duplication`:
  an item, a category subtree or a whole catalogue) passes every
  extension namespace through that extension's optional
  `duplicate_data/2`, asked even while it is disabled, so an external id
  never ends up on two rows. Copies get no slug: slugs are unique
  across the whole table.
- **UI conventions** — sentence case everywhere but acronyms and names;
  unset values "— X not set —", prompts "— Select X —"; every field label is
  core's, and no field is wrapped in daisyUI's `.fieldset` (it shrinks the
  label to 12px). Enforced by `test/web/ui_conventions_test.exs`; the rules:
  `dev_docs/guides/2026-09-19-ui-conventions.md`.
- **Item form: place and suppliers wait for Save** — an item form event
  handler never moves the item or writes a supplier row. The place is picked
  in the Details tab's Location section (`Web.ItemLocation`: a folder ›
  catalogue › category tree of the item's kind) and moved on Save through the
  move functions; the payload's `category_uuid` is dropped. Supplier changes
  (add, cost, remove, primary, the row dialog) are staged in
  `Web.SupplierDraft`, keyed by supplier because a price revision replaces the
  row's uuid, and applied after the item saves; a value that would not save
  blocks the whole save.
- **Item form: staged state survives a reconnect** — a reconnect mounts a new
  process, so anything the form holds only in assigns is carried in hidden
  fields and put back by the form's `phx-auto-recover`
  (`Web.ItemFormRecovery`; the Dependencies rows are a form of their own,
  `DependencyDraft.restore/6`). Each compares with what the page was loaded
  with, so only the person's own changes go back over a fresh read. New staged
  state is added there too, or it is lost without a word; the form that
  carries it must render even when empty, since LiveView recovers a form only
  into one with the same id.
- **Dimensions and unit conversions** — an item's `unit` is its base unit;
  `Catalogue.convert/5` converts a quantity between it, `m2`, `m3` and
  `pack` from the item's dimensions and pack size (the supplier row's pack
  wins when given), and `Catalogue.supplier_cost_per/3` expresses a
  supplier's cost per any of them. Both are pure (`Catalogue.Units`): they
  read the structs they are handed, never the database, and must stay that
  way. All `Decimal`, nothing rounded, and every multiplication is done
  before the one division — a conversion written as "factor, then multiply"
  turns 830 into 830.000…1. `Item.area_m2/1` / `volume_m3/1` use the same
  constants as the generated columns; `test/catalogue/item_dimensions_test.exs`
  holds the two together. The metadata fields `width` / `height` / `depth`
  are unrelated free text. On the admin side: the item form's "Dimensions
  and packaging" block shows the area and volume live from the changeset;
  the supplier row dialog stages `cost_unit` / `pack_size` as terms (no
  price revision); `:detail_items` has six optional size columns whose id
  is the item field and the sort (`Components.size_columns/0` — a new one
  needs a `TableConfig` column, a `column_priority/1` clause, and an entry
  in `Items`', `Search`'s and `BrowseState`'s sort lists). Listings, search,
  counts and the API take `dimensions:` (`Catalogue.filter_by_dimensions/2`:
  an exact value or `{min, max}` per dimension); the detail page's Filters
  pop-up drives it through `?size=` (`Web.SizeFilter`), offered only where
  `Catalogue.catalogue_has_sizes?/1`. The page passes every item filter as
  one list (`item_filters/1`) — a new listing or count takes that list,
  never `value_slugs:` alone. The shop API reads and writes the size
  fields and filters by them (`*_min` / `*_max`), with no sort (the keyset
  order is the cursor's) and no supplier cost.
- **Pricing** — chain is `base → markup → discount`.
  `Catalogue.item_pricing/1` is the one-stop API for UIs; pure helpers live on
  `Item`.
- **Internal categories** — `internal` on a category keeps it, its whole
  subtree and every item filed there out of `ItemPicker`,
  `ItemSelectorModal` and `CatalogueBrowse` even where the host's scope
  names it; each takes `include_internal` to show them. The hidden set is
  `Catalogue.internal_category_uuids/0` (the flagged categories plus their
  descendants); an uncategorized item is never internal, and catalogues
  have no flag. A preselected item from one stays usable but its details
  stay closed, and the admin pages only badge it. Never shrink a scope's
  `category_uuids` or `catalogue_uuids` to apply it — an emptied list
  means everything; the fetch layer's `exclude_internal` does the
  filtering. Pinned by `test/web/internal_category_popups_test.exs`.
  `CatalogueBrowse` is live through `Web.ComponentRelay` like the modal,
  so a category becoming internal leaves an open embed too.
- **Notes for AI** — `ai_notes` on catalogues, categories and items: one
  language, never shown by the pop-ups, never machine-translated, logged
  only as "changed". `Catalogue.ai_notes_for_item/1` gathers an item's with
  its catalogue's and categories', general first. The Universal JSON
  export carries them, and "Notes for AI"
  is an import column.
- **Item dependencies** — the item form's Dependencies tab adds a target
  through one pop-up tree like the Location chooser's
  (`PlaceTree.places/2` with `items: true`, built on open, the item itself
  pruned; a pick selects, Add stages it and closes; rows reorder by
  dragging), is staged in `Web.DependencyDraft` and written on Save by
  `Catalogue.put_item_dependencies/3` (replace-all; writes nothing when the
  list is unchanged). The form passes `expected:` — the rows it loaded —
  so a list another admin saved meanwhile is never overwritten
  (`:dependencies_changed`, their list is loaded), and it looks for that
  conflict (`dependencies_conflict?/3`) before writing the item itself;
  an untouched tab picks up such a save live. Informational only: nothing prices or expands them.
  A soft trash leaves a row listed as "in trash"; a permanent delete of
  either end cascades it away, and the permanent-delete dialogs say how
  many other items lose a line (`count_outside_dependents/1`). Duplicating
  a category or catalogue points a target copied in the same operation at
  its copy. `list_item_dependents/1` answers "who lists this?" for internal
  callers; the modal's `show_dependencies` adds a "Needs" row to its item
  details, leaving out targets the popup hides. Import/export: the
  Universal JSON names each target by uuid, SKU and names; a Dependencies
  column (that JSON, or typed `8 × SKU; 2 × SKU`) is read by
  `Import.DependencyCell` and linked after every row exists
  (`Catalogue.resolve_import_ref/2`: the uuid while it names a live row,
  else a unique SKU or name); a line with no match is reported by row and
  the item imports anyway.
- **Smart catalogues** — `Catalogue.put_catalogue_rules/3` (replace-all,
  transactional, one `smart_rules.synced` activity), `list_catalogue_rules/1`,
  `list_items_referencing_catalogue/1` (warn before deleting a referenced
  catalogue). Narrative: `guides/smart_catalogues.md` (ships in the package,
  pinned by `test/smart_catalogues_guide_test.exs`).
- **Search** — `Catalogue.search_items/2` + `count_search_items/2` and scoped
  wrappers; `:include_descendants` (default true) expands category subtrees.
  Known perf tradeoff: ILIKE over JSONB, no trigram index — acceptable at
  current volumes.
- **Attachments** — `PhoenixKitCatalogue.Attachments` wires the featured image
  and per-resource file folder into the catalogue/item forms (category form:
  featured image only). LVs must call `Attachments.inject_attachment_data/2`
  before save.
- **Media folder layout** — `PhoenixKitCatalogue.MediaFolders` is on by
  default: `mix.exs`'s `application/0` `env:` installs it as both
  attachment hooks, giving `Catalogues/<catalogue>/<category…>/<item>` and
  `Catalogues/PDF`. The defaults act as a pair — a host setting either key
  gets the old behaviour for the other — and `nil` in both turns it off.
  While it is in use, `MediaFolders.follow/2` (called by the context after
  `update_*` and every move) renames and moves a record's folder with it,
  but only a folder still where and as the hooks put it. A new path that
  renames or moves a catalogue, category or item calls `follow/2` too; a
  bulk path reads its `before` side with `MediaFolders.moving_items/1`
  inside its transaction. `update_items/2` (the shop API's batch write) follows
  its changed rows in one pass after the commit. Called inside a caller's
  transaction, as the shop API's price, availability and image writes do (they
  also reach `update_item/3` through `attach_files/3`), that "after" is only
  after its own statements: the activity entries, their announcement and the
  catalogue's bulk events go out before the caller commits (`broadcast: false`
  holds back the catalogue events, not core's activity announcement), the folder
  pass runs inside the transaction, and neither it nor the activity insert runs
  under a savepoint, so a failing statement of either aborts the caller's
  transaction while the function still answers `{:ok, _}`. Such a caller writes
  only rows that move no folder. A caller moving many items
  uses `move_item_to_category_deferred/3`, which returns the `{before, moved}`
  pair (`before` is the row the move locked, not the caller's copy), and hands
  the pairs to `Catalogue.follow_moved_items/2` once; that re-reads the moved
  rows in one query first, so a rename made meanwhile is followed too, and the
  caller runs it in an `after` so that a row that raises does not leave the
  earlier moves' folders behind (`update_products` does). A pass costs per
  renamed record about 12 queries and 2 advisory locks (the folder-tree lock
  and a name lock; a plain move into one container is one `UPDATE` for the whole
  group): 100 renames through `update_items/2` measured 1,209 queries and 187 ms
  against 206 and 37 ms with the layout off, with core's settings cache running
  (without it each rename adds some 35 settings reads, which the test environment
  shows). `MediaFolders.follow/2` renames one folder at a time, so a 500-row
  rename (the API's cap) is some 6,000 post-commit queries in the request.
  A hard delete asks
  `MediaFolders.release_plan/1` before it deletes and hands the plan to
  `release/1` after, which renames the record's folder to its deterministic
  name (with a UUID suffix when occupied) so a new record of that name cannot
  adopt the old files. A trash leaves the trashed records' own folders where
  they are.
  A test that changes a hook key uses
  `Test.MediaHooks`, never `Application.delete_env/2` — that would strip
  the defaults from every later test. Flat pre-layout folders are the
  media reorganizer's (`mix phoenix_kit.media.reorganize --source
  catalogue`).
- **Metadata** — opt-in fields on items/catalogues stored in `data["meta"]`;
  definitions in `PhoenixKitCatalogue.Metadata`, whose labels are gettext-wrapped
  at call time — do not cache them. Unknown stored keys pass through as legacy
  rows.
- **Attribute sets** — one dimension from one vendor, stored as a MANAGED
  entities blueprint named `catalogue_set_<slug>` with `locked_keys`; items
  attach sets through the catalogue-owned join table. `contract/1` validates the
  blueprint on every resolve and surfaces `{:error, :contract_broken}` rather
  than guessing. Writes fail loudly with `:entities_disabled` when entities is
  off; reads degrade quietly to `[]` / `nil` / `%{}` / `0`.
- **Supplier contacts** — `Catalogue.SupplierContacts` is the one writer of
  both the contact rows and the supplier's legacy `contact_info` column,
  which it keeps as the summary of the primaries in kind order. A
  `create_supplier`/`update_supplier` that changes `contact_info` is routed
  through it in the same transaction (the text becomes the primary of the
  kind it looks like — the only primary, unless the supplier already has
  primaries of several kinds), so a supplier that has only ever used
  `contact_info` reads back exactly what was written. Never write `contact_info` with `update_all` or a
  changeset of your own. Resolve maps of local suppliers take `email`,
  `phone` (and a missing `website`) from the primaries. The module has no
  supplier form (suppliers are managed in CRM), so there is no editor here;
  hosts call `put_supplier_contacts/3` and friends.
- **Supplier fields** — admin-defined extra fields on supplier rows, one
  singleton blueprint (`catalogue_supplier_fields`) under its own owner key.
  Entities owns the field *definitions*, the catalogue owns the *values*; the
  blueprint is not an attribute set and must never land in the set registries.
- **Import** — `PhoenixKitCatalogue.Import` is a source registry
  (`Import.Source.Universal` for CSV/XLSX, `Import.Source.Pro100` for Pro100
  cabinet-software data); execution goes through `Import.{Mapper, Executor}` and
  the `ImportLive` wizard (ETS buffering). A text upload is UTF-8 by the time
  a parser sees it (`Import.Encoding`): UTF-8 and UTF-16 with a byte-order
  mark are read as they are, and any other text file is in a single-byte
  code page its bytes cannot name — Windows-1252, -1257 and -1251 give the
  same byte different letters. The wizard's encoding step proposes a page
  and previews the file in it; a parser applies only the page the operator
  confirmed (`encoding:`), never a guess of its own, and every later parse
  of the same upload passes the wizard's `file_encoding`. A NUL byte, or a
  byte the confirmed page does not define, is refused. The import task, not
  the page, writes `import.completed` / `import.failed`, so the outcome is
  logged when the operator has closed the tab. A size column
  (`length_mm`, `width_mm`, `thickness_mm`) is millimetres — a plain number,
  comma or dot decimal, an `mm` suffix tolerated — and a value in any other
  unit rejects the row; it is never converted. So does a value its
  column cannot hold (`Item.fits_column?/2`: more integer digits or
  decimals than the `numeric` keeps, a supplier SKU over 100 characters),
  and a thousands-grouped `1,200`, which is not read as 1.2 — a bad cell is
  a row error, never a Postgres error that stops the import halfway. A
  bare "Currency" header is not taken for the supplier's. The supplier-row columns
  (`supplier_sku`, `supplier_cost`, `supplier_currency`,
  `supplier_cost_unit`, `supplier_pack_size`) travel as `:_supplier_terms`
  and are written with the row the executor attaches to the item, so they
  need a supplier (a mapped column or the fixed one); without one they are
  not saved: the mapping and confirm steps warn before the import
  (`ImportLive.orphan_supplier_values/2`, never blocking), and the result
  counts the rows (`supplier_values_skipped`) for the report, next to the
  rows whose supplier was named but whose supplier row did not save
  (`supplier_rows_failed`). A cost unit
  is never coerced to `piece` the way an item's unit is. A unit label is
  read as the import's content language labels it (the wizard's language
  tab; the operator's Gettext locale when multilang is off) before the
  language-blind alias table (`Mapper.aliased_unit/2`): `год` is the
  Ukrainian hour and the Russian year, and a translation or alias that makes a second such clash
  fails `test/import/mapper_test.exs`. `Mapper`'s `@exact_headers` is tried before
  the substring patterns and holds the export's own keys, so an exported
  file maps itself.
- **Export** — `PhoenixKitCatalogue.Export.build/1` with a
  destination/format registry (Universal JSON, Pro100); UI in `ExportLive`,
  download via the permission-gated `ExportController`, which answers 400 for
  a destination, format or uuid it does not know (`build/1` raises on them).
  Inbound mirror of the import sources. The Universal JSON carries the
  dimensions and pack size as decimal strings (not the derived area and
  volume) and each item's current supplier rows as `suppliers`, the primary
  first; the JSON import reads the first one back, so a round trip keeps
  one supplier per item (`test/import/dimensions_import_test.exs`).
- **PDF library** — `Catalogue.PdfLibrary` + `Workers.PdfExtractor`.
  Content-hash dedup on core `phoenix_kit_files`; search is literal ILIKE with a
  trigram fallback. `enqueue_extraction/1` fails visibly when the host Oban
  queue is missing; `requeue_stuck_extractions/1` is the operator-driven heal
  for stuck rows. Engine selection lives in `Catalogue.PdfEngines` (pdfium as a
  precompiled NIF, poppler as fallback when installed).
- **Vendored pdf.js viewer** — `priv/static/pdfjs/` is the prebuilt pdf.js
  4.10.38 generic viewer, served at `/_pdfjs/` and shipped in the Hex package
  (see the `files:` comment in `mix.exs`). `cmaps/`, `standard_fonts/`,
  `locale/` and `images/` are needed at runtime. When upgrading, drop what the
  distribution adds for development: the `*.map` source maps and the
  `//# sourceMappingURL=` lines pointing at them, the demo
  `compressed.tracemonkey-pldi-09.pdf` (set `defaultUrl` in `web/viewer.mjs`
  to `""` — the viewer then opens empty without a `?file=`), and
  `web/debugger.mjs`/`.css` (only loaded when `pdfBugEnabled`, which the
  production build hard-wires to `false`). Together that was ~9.8 MB of the
  17.8 MB directory.
- **Place pickers** — every place choice (a category's parent, a move
  target, the import/export catalogue, the item form's Location) is core's
  `PhoenixKitWeb.Components.TreePicker` over a `Web.PlaceTree` tree, never a
  flat list. Core's defaults are not the catalogue's: pass `pickable`,
  `path_skip={[:folder]}` and, with `name`, `post={&PlaceTree.post/1}` (the
  bare uuid, `""` for the top level). The host handles
  `{TreePicker, id, value}` and re-checks the id against live data.
- **Item picker** — `<.item_picker>` LiveComponent; the parent LV needs
  `handle_info/2` clauses for `{:item_picker_select, id, item}` and
  `{:item_picker_clear, id}`. It needs no form around it and no overflow rules
  on its container — see the two Landmines above for why.
- **Item selector + browse stack** — `Components.{ItemSelectorModal,
  CatalogueBrowse, Browse}` over `Catalogue.BrowseState` (a pure reducer). Scope
  is a security boundary fixed at init; selection is only ever for rendered
  uuids; host messages are `{:items_selected, …}`, `{:item_selector_closed, …}`,
  `{:catalogue_browse, …}`. The modal is live while open through
  `Web.ComponentRelay` — a per-open process that subscribes for the
  component and delivers debounced refreshes via `send_update/3`, so hosts
  never handle catalogue PubSub; reuse it for any other embedded component
  that must follow the catalogue. Read the moduledocs before touching selection,
  quantities (native number input, `qty_change` / `qty_commit`), the checkbox
  column, the context header, `show_tray`, or the `show_item_details` page
  (on by default; `false` is the opt-out for exposure-sensitive embeds).
- **Supplier comments** — one `phoenix_kit_comments` thread per item × supplier
  row (`"catalogue_item_supplier"`), keyed on the thread uuid in
  `item_supplier_info.metadata["comment_thread_uuid"]`. Server-owned, survives
  price revisions and removal — removal CLOSES the row, never deletes it. A
  pair's thread is known before its row exists (`thread_for_pair/2`: the
  inherited one, else a name-based uuid of the pair), which is how the item
  form takes comments on a supplier it has only staged. Never
  the CRM company's thread. The admin/activity back-link resolver self-registers
  via `resource_links/0`, so no host config is needed. See
  `Catalogue.SupplierComments`.
- **Catalogue folders** — `Catalogue.list_folder_tree/1`, `move_folder/3`,
  `move_catalogue_to_folder/3` and friends drive the Finder-style tree on the
  index page; soft-delete, plus `delete_empty_folder/2` for a folder with no
  live children.
- **AI translation** — `ai_translatables/0` plus
  `PhoenixKitCatalogue.AITranslatable` integrate with `phoenix_kit_ai`; the
  operator-facing sweep is `Workers.TranslationSweepWorker` driven by
  `Web.Settings` and the Translations page. The worker is a source for
  `phoenix_kit_ai`'s `PhoenixKitAI.TranslationSweep`, which owns the chain,
  the caps and the recorded outcome; the worker supplies settings,
  candidates and prompts, and keeps its name because scheduled jobs point
  at it.
- **Extension slot** — `PhoenixKitCatalogue.Extension` is the behaviour a
  sibling implements to add a section to the item/category forms and own a
  namespace under `data`. Discovery is duck-typed through
  `PhoenixKit.ModuleRegistry` (`catalogue_extensions/0`), so an implementer
  never has to depend on this package at compile time and forms without a
  registered extension must render exactly as before.
- **Table stack** — `Web.{TableQuery, TableConfig, TableToolbar, ViewConfig}`
  back the sortable/filterable admin tables; reuse them instead of hand-rolling
  table state in a new LV.

## Versioning & releases

SemVer. The version is single-sourced in `mix.exs` (`@version`); `version/0`
reads it at compile time and the behaviour test asserts against
`Mix.Project.config()[:version]`, so nothing else needs bumping.

Release procedure (the steps the maintainer runs):

1. Bump `@version` in `mix.exs`; add a `CHANGELOG.md` entry headed `## x.y.z - YYYY-MM-DD`.
2. `mix precommit` clean.
3. Commit (`"Bump version to x.y.z"`) and push; verify the push landed.
4. `mix hex.publish`.
5. Tag, matching the form of the newest existing tag (`git tag --sort=-creatordate | head -1` shows it), and push the tag.
6. No GitHub release. `gh release list` stops at v0.19.0 (2026-08-24) even
   though tags have continued through v0.30.1 — releases since then have
   never gotten a `gh release create`, and the CHANGELOG entry is the release
   note instead. Don't create one from the mere presence of older releases in
   the list; that's the same regression this file previously carried before
   being generalized away.

Tags are immutable pointers: never tag before the commit is pushed and the
publish has succeeded.

## Pull requests & commits

- Commit messages start with an action verb (`Add`, `Update`, `Fix`, `Remove`, `Merge`).
- Version bumps and CHANGELOG entries land with the release commit on upstream, not in feature PRs.
- **PR reviews:** `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` (`CLAUDE_REVIEW.md` for Claude); `FOLLOW_UP.md` beside it records how each finding was resolved. Severities: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`, `NITPICK`.
- **Every other review and note** (a release review, a review of direct commits, a handoff, a plan): see "dev_docs" below. `dev_docs/pull_requests/` holds pull requests only.

## dev_docs

Notes for people and agents working on this repository, laid out as core's
`dev_docs` is (core's `AGENTS.md`, "dev_docs"). `dev_docs/README.md` has
the same table with more words.

| What you are writing | Where it goes |
|---|---|
| A review of one pull request | `dev_docs/pull_requests/{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
| A release review (everything since the last release, before the next) | `dev_docs/release_reviews/{version}/{AGENT}_REVIEW.md` |
| Any other review (direct commits, a batch of merges, a topic, a week, a quality sweep) | `dev_docs/reviews/{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |
| A handoff, or a bug report or spec sent by a host or a module | `dev_docs/handoffs/{YYYY-MM-DD}-{topic}.md` |
| The design of a change (a design spec, a build plan, a decision record) | `dev_docs/plans/{YYYY-MM-DD}-{topic}.md` |
| The diagnosis of one bug | `dev_docs/investigations/{YYYY-MM-DD}-{topic}.md` |
| A pattern checked across the codebase | `dev_docs/audits/{YYYY-MM-DD}-{topic}-audit.md` |
| How a part of the module works, for contributors | `dev_docs/guides/{YYYY-MM-DD}-{topic}.md` |

- ⚠️ **`dev_docs/pull_requests/` holds pull requests only.** Every folder in it starts with a real PR number. A review of anything that is not one PR goes to `release_reviews/` or `reviews/`. A review of several PRs at once writes one file per PR there and its summary in `reviews/`.
- **Only `pull_requests/` has a `{year}/` level.** `release_reviews/` is by version (`0.53.0`, no `v`), `reviews/` by the day of the review and a topic (`2026-09-13-quality-sweep`).
- **A release review is filed under the version it is for**, not under a date. The folder is made when the first review is written, and is used by every agent reviewing that release. The CHANGELOG entry of the release links to it.
- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`, `GEMINI_REVIEW.md`, …) and never edits another agent's, except to fix a link to a moved document. A second review of the same thing by the same agent is a new section in its own file, or a file with the date in its name (`CLAUDE_REVIEW_2026-12-21.md`). A synthesis of several agents' reviews is `AGGREGATED_REVIEW.md`.
- **A review is written to its file, not only said in the chat.** A review that fixed things names the commits.
- **Nothing is kept directly in `dev_docs/`** except `README.md` (and `todos.md`, if one is started). A note that fits no folder is a handoff.
- **Moving a document:** `git mv` it, then fix the links to it (`git grep` the old path: plans, handoffs, other reviews, `CHANGELOG.md`, `mix.exs`, and comments in `lib/` and `test/` cite these paths).
- ⚠️ **`dev_docs/` is never published.** The Hex package is the `files:` list in `mix.exs` (`lib`, `priv/…`, the root `guides/`, `README.md`, `CHANGELOG.md`, `LICENSE`, …). A document a host application needs goes into `guides/` at the repository root (as `guides/smart_catalogues.md` does), never into `dev_docs/`.

## TODOs

- Convert the runtime `Gettext.gettext(Backend, "…")` call sites to the macro
  form with `use Gettext, backend: PhoenixKitCatalogue.Gettext` per module.
  Once no runtime-form strings remain, extraction works normally and the
  hand-maintained `.pot` rules above can be dropped.
- Item search uses ILIKE over JSONB with no trigram index. Add one when
  catalogue volumes make the scan visible in page timings.
