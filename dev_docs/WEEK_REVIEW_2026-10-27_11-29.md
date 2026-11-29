# Pre-release review — phoenix_kit_catalogue, v0.50.0 → 2026-11-29 (Claude)

**Range**: `v0.50.0..8c502569` — 22 commits, one merge (PR #161), the rest
direct to main: the core floor raise to 3.5.0, the CSP handler sweep, V7
numeric dimensions and unit conversions (model, admin UI, shop API,
import/export), day/week/month/year price units, and V8 supplier contacts.
~8,000 lines added across 91 files.
**Reviewer**: Claude (Opus 5.5), after the merges, before the next Hex release.
**How it was reviewed**: five read-only passes over the cumulative diff and
the current files:
- V7 core (schemas, `Units`, `Items`/`Search` filters, migration);
- the dimensions admin UI and shop API;
- import/export and price-unit aliases;
- supplier contacts and V8 (the Codex review of #161 read first, its
  findings not re-reported);
- CSP, the dependency floors, CHANGELOG and AGENTS.md.

Every finding below was checked again against the code that produces and
consumes it before anything was changed. Most were reproduced by a probe
test, which was deleted afterwards.

Severities: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`,
`NITPICK`.

## Fixed

### BUG - HIGH — a number too large for its column raised Postgres errors from every write path
`schemas/item.ex`, `schemas/item_supplier_info.ex`, `import/mapper.ex`

**The problem.** The changesets checked only `> 0` for the V7 columns:
- `length_mm` / `width_mm` / `thickness_mm` are `numeric(10,3)`;
- `pack_size` on both tables is `numeric(14,4)`.

They also had no upper bound for the supplier row's older `unit_cost` /
`min_order_qty` (`numeric(14,4)`), and no length check for `supplier_sku`
(`varchar(100)`). A value over the column's limit raised `Postgrex.Error`
(22003 / 22001), and each path failed in its own way:
- **Item form:** the LiveView crashed and remounted, losing every staged
  supplier row and dependency.
- **`create_products`:** the whole batch failed, breaking the "answer per
  row" rule.
- **`update_products`:** the row answered `internal_error` instead of
  `validation_failed`.
- **Import:** one bad cell aborted the import task halfway. The rows
  before it stayed imported, and nothing reported the failure.

**The fix.** `Item.validate_column_digits/2` (also used by
`ItemSupplierInfo`) refuses a value with too many integer digits, giving
"must be less than 10000000". `Item.fits_column?/2` is the same check
for the importer, which now reports such a cell as a row error. A
supplier SKU over 100 characters is now a row error too
(`:invalid_supplier_sku`) and a changeset error.

### BUG - MEDIUM — a value with more decimals than its column keeps was silently rounded
`schemas/item.ex`, `schemas/item_supplier_info.ex`

**The problem.** The docs, the API tool text and the form readout all
said sizes are "stored as given", but Postgres rounded `18.0004` to
`18.000`. Some consequences:
- The struct a save returned disagreed with the row: `thickness_mm`
  kept the input while `volume_m3` came from the rounded value.
- `0.0004` passed `> 0`, was rounded to 0 and failed the CHECK, so the
  person saw "must be greater than 0" for a positive number.

**The fix.** The same validator refuses more than 3 decimals for a size
and more than 4 for a pack, cost or minimum order, with "has more than N
decimal places". The API tool text now states both limits.

### BUG - HIGH — a sort by a size column was lost on reload and reset every other open page to Manual order
`web/catalogue_detail_live.ex`

**The problem.** `detail_items_sort_field/1` still whitelisted only the
five pre-V7 fields. A size sort was stored as `"length_mm:asc"` but read
back as `:position`, both on a fresh mount and in every other admin's
page through the `:catalogue_view_sort_changed` broadcast. The popup and
the widgets (through `BrowseState`) did sort by length, so the admin
page and the embeds disagreed.

**The fix.** The guard is now `@items_sort_field_strs`, the list the
sort event already uses. A new test covers a reload and a second open
page.

### BUG - HIGH — a legacy `contact_info` write of a different kind kept the old primary
`catalogue/supplier_contacts.ex`

**The problem.** A typed write (email, phone or url) replaced only its
own kind's primary. For a supplier that had only ever used
`contact_info`:
- `"sales@x.ee"` and then `"+372 5555 1234"` read back as
  `"+372 5555 1234, sales@x.ee"`;
- `resolve_supplier/1` kept reporting the replaced email to consumers.

That broke the moduledoc's and AGENTS.md's promise that a
contact_info-only install reads back exactly what it wrote.

**The fix.** When the supplier has at most one primary (the shape of
every legacy install and of the backfill), the text becomes the only
primary and the other kinds step down, as free text already did. A
supplier with primaries of several kinds still keeps them; the existing
test for that passes unchanged. A new test writes five texts of
different kinds in turn.

### BUG - MEDIUM — the `create_products` dry run previewed rows that the real call refuses
`api/create_products.ex`

**The problem.** The preview answered `"created"` from the raw
attributes. A row with `thickness_mm: 0`, `"long"` or an oversized size
was previewed as created, and the confirmation fingerprint approved a
plan that differed from the outcome.

**The fix.** The preview builds the item changeset and answers
`validation_failed` with the changeset's errors. A test checks that the
dry run and the real call give the same answers. Constraint errors (a
taken slug or external id) still only show on the write.

### BUG - MEDIUM — a bare "Currency" header rejected every row of a price list with no supplier
`import/mapper.ex`

**The problem.** `"currency"` auto-mapped to the supplier's currency. A
`€` in that column became `:invalid_currency_code` on every row, even
though without a supplier the value would have been thrown away anyway.

**The fix.** Only `supplier_currency` / "Supplier currency" auto-map
now. The test that relied on the bare header uses the explicit one, and
a new test pins that the bare header is not mapped.

### IMPROVEMENT - MEDIUM — a thousands-grouped `1,200` imported as 1.2 mm
`import/mapper.ex`

**The problem.** A lone comma was always read as the decimal point, so a
US-formatted export of a 1200 mm length was off by a factor of 1000.

**The fix.** `^[1-9]\d{0,2},\d{3}$` is now refused as ambiguous.
`0,125`, `6,5` and `12,25` still read as decimals.

### IMPROVEMENT - MEDIUM — skip-duplicates ignored the sizes
`import/mapper.ex`

**The problem.** "Birch plywood" at 18 mm was skipped as a duplicate of
the 12 mm item with the same name and price.

**The fix.** `sizes_match?/2` compares the three dimensions and the pack
size. A row without a value matches any item, the same tolerance
`item_type_matches?` has.

### IMPROVEMENT - MEDIUM — `convert/5` accepted NaN and ±Infinity, and m³ never reached m²
`catalogue/units.ex`

**NaN and Infinity.** `convert(item, "NaN", …)` answered
`{:ok, #Decimal<NaN>}`, although the doc promises an `ArgumentError`.
Both the binary and the `%Decimal{}` clause now require a finite number.

**m³ to m².** An item counted in m³ answered `:not_convertible` for m²
in both directions, although its thickness alone is enough. It now
converts both ways through `thickness_mm`, and the moduledoc lists the
pair.

### IMPROVEMENT - MEDIUM — supplier contact edits crashed on a supplier deleted meanwhile
`catalogue/supplier_contacts.ex`

**The problem.** `lock_supplier!/1` used `one!`, so an edit from a form
open on a supplier another admin had deleted raised
`Ecto.NoResultsError`.

**The fix.** It now uses `one/1`, and every edit answers
`{:error, :not_found}`. The specs of put/add/delete say so, and a test
covers it.

### NITPICK — fixed alongside
- **Contact error options.** `Suppliers.contact_error/3` dropped each
  contact error's options, so a `%{count}` would have shown literally. It
  now adds each error with its options.
- **Cost-unit lookup.** The supplier cost-unit lookup used
  `String.downcase/1`, not `unit_key/1`, so a decomposed `päev` failed
  as a cost unit while resolving as an item unit.
- **Pack-size errors.** The item's and the supplier's pack-size errors
  shared `:_pack_size_error`. The supplier's is now
  `:invalid_supplier_pack_size`, so the error says which column it is.
- **"1 rows".** "%{count} rows: supplier values skipped (no supplier)."
  read "1 rows". The msgid is now count-neutral ("Rows whose supplier
  values were skipped (no supplier): %{count}") in all six locales.
- **Size filter.**
  - `?size=t:18-12` now means 12–18 instead of an empty list.
  - A `?size=` on a catalogue with no sized item left no longer filters
    a list whose pop-up has no control to clear it.
- **CSP lint.** The lint is case-insensitive (`onError="…"` runs in a
  browser). The JS check also catches unquoted, backtick and `${…}`
  values and `setAttribute("on…")`.
- **AGENTS.md.**
  - The dependency floors are now ai `~> 0.27`, entities `~> 0.7` and
    comments `~> 0.5`.
  - The JS-hooks section now says that skipping `js_sources` also loses
    the declarative CSP handlers.
  - `API.Gate` is described as a fail-closed net, since no admitted core
    lacks the gate.
  - The shop API is "included in" 3.5.0, not "shipped by" it.
  - The facade section list is complete.
  - The column limits are documented.
- **`mix.exs`.** The "0.24 is the floor" comment no longer contradicts
  the `~> 0.27` pin.

### Gate fix (not a review finding): the item-form snapshot broke on the latest core
`test/web/extension_slot_test.exs`

`8c502569` ("lib upgrades") pulled a core whose decimal `<.input>`
renders `data-pk-zero-clear` instead of inline handlers, and whose
theme bootstrap gained a second inline script. The suite failed on a
clean checkout of `main`.

The snapshot pins the item form, and must hold on every core the pin
admits. Its normalizer now drops core's inline scripts and theme
stylesheet, and maps both zero-clear forms to one token. The module's
own scripts are still covered: `csp_inline_tags_test.exs` guarantees it
renders none.

## Recorded, not fixed

- **CHANGELOG `## Unreleased` covers only the CSP work.** Left for the
  release commit (the review workflow does not touch the CHANGELOG). The
  entry should cover:
  - **Requirements:**
    - the phoenix_kit floor `>= 3.10.0 and < 4.0.0` (raised to 3.5.0 in
      59df88c0, then to 3.10.0, core's first CSP release, after this
      review);
    - migrations V7 and V8, which need `mix phoenix_kit.update`.
  - **Added:**
    - V7: dimensions, pack size, `area_m2` / `volume_m3`, the supplier
      `cost_unit` / `pack_size`, and `convert/5` /
      `supplier_cost_per/3`;
    - the item form's Dimensions block, six size columns and the
      `?size=` filter;
    - API size fields and `*_min` / `*_max`;
    - import size and supplier-term columns, the orphan warning and
      `supplier_values_skipped`, and the Universal JSON `suppliers`;
    - day/week/month/year units with aliases in every locale;
    - V8 supplier contacts, and `email` / `phone` / `website` in the
      local resolve map.
  - **This review's fixes:** column limits, the size-sort reload, the
    legacy contact primary, the dry run, the bare Currency header and
    `1,200`.
  - **The CSP entry:** the review found the module CSP-clean only from
    core 3.10.0, because cores 3.5–3.9 render `<.preview_card>`'s inline
    carousel handlers in `ProductCard`. The floor is now 3.10.0, so the
    entry holds on every admitted core; it should say the floor is why.
- **Supplier contacts: a refused legacy write inside a caller's
  transaction still rolls it back** (`apply_legacy_contact_info/1`).
  The supplier row has already been written in the same transaction, so
  returning `{:error, _}` without a rollback would commit an unsynced
  `contact_info`. Ecto offers no savepoint here. It is reachable only
  when a stored contact fails validation, i.e. a row written behind the
  context or a validation tightened later.
- **Supplier contacts, smaller items:**
  - A `contact_info` write returns the struct from `update_all`, so the
    caller's preloads come back `NotLoaded`.
  - The legacy path logs only `supplier.updated`, so the contact
    changes it makes are not in the trail.
  - The V8 backfill leaves `contact_info` untrimmed beside the trimmed
    contact (harmless: re-saving either form changes nothing).
- **The import executor's `attach_supplier` error branch only logs.**
  With the mapper now checking the column limits, nothing known reaches
  it, but a failure there would still drop the supplier link without
  counting the row.
- **Bare `Length` / `Width` / `Thickness` headers auto-map to the `*_mm`
  targets.** A unitless `1,25` meant in metres imports as 1.25 mm. This
  was kept on purpose: the mapping step shows the target, and dropping
  those headers would make every Estonian/English sheet map by hand.
- **Import orphan warning** (`ImportLive.orphan_supplier_values/2`): it
  is skipped for mode `:existing` even with no supplier picked
  (`{:existing, nil}`).
- **Shop API `list_products`:** negative or `min > max` size bounds are
  accepted and answer 0 items, rather than `invalid`.
- **Item form:** the "Cost is per" options offer m², m³ and pack for
  time-unit items, where `convert/5` can never reach them.
- **Thumbnails:** a thumbnail hidden on the dead render can reappear
  after LiveView's join patch strips the inline `display:none`. This
  predates the CSP change.
- **Dead feature detection after the 3.5.0 floor:** `API.Gate.available?/0`,
  `Components.card_media_frame/0` and `table_fit/0`. All of them are
  harmless.
- **Missing time-unit aliases:** `дн.`, `нед`, `мес`, `міс`, `тиж`,
  `wks` / `yrs` / `mos`, the German datives and the Estonian `nädalad` /
  `aastad`.

## Checked and found correct (highlights)

- **`Units` arithmetic:**
  - It multiplies everything and divides once, last (830 €/m³ comes out
    as exactly 46.6875 €/sheet).
  - The constants match the generated-column SQL.
  - `revise_unit_cost/3`, `Duplication`'s `@supplier_fields` and
    `SupplierDraft` all carry `cost_unit` / `pack_size`.
- **V7 / V8 migrations:**
  - They are idempotent, and the CHECK names match `check_constraint/3`.
  - `expected_schema.ex` matches both.
  - The V8 backfill `CASE` agrees with `SupplierContact.classify/1` on
    90 hand-picked and 6,000 fuzzed inputs, run through psql.
- **Supplier contacts:**
  - Every writer takes the supplier row lock first, and there is one
    lock, so there is no deadlock ordering.
  - The one-primary-per-kind partial index matches `unique_constraint`.
- **Size columns:**
  - The header and body cells line up.
  - Every id has a `column_priority/1` clause and is in the sort lists
    of `Items`, `Search`, `BrowseState` and `TableConfig`.
- **Size filter:** `?size=` decoding is regex-gated and creates no atoms.
- **Import round trip:** all 18 Universal JSON keys map back to
  themselves, and `supplier_values_skipped` counts rows, not values.
- **CSP:**
  - The listeners are capture-phase on `document` and installed once.
  - `sweepBrokenImages` covers images that failed before the script ran.
  - The zero-clear behaves like the old inline code.
  - No `on*=` attribute is left in `lib/`.
- **The 3.5.0 floor:** the package compiles with `--warnings-as-errors`
  against the published phoenix_kit 3.5.0, and every core API the range
  newly calls exists there.
- **Gettext:** every new msgid is in `default.pot`, all six locales and
  `test/gettext_test.exs`.

## Follow-up: core floor raised to 3.10.0

After the review, at the maintainer's request, the `:phoenix_kit` pin went
from `>= 3.5.0 and < 4.0.0` to `>= 3.10.0 and < 4.0.0` (core 3.10.0,
2026-11-28, is core's first Content-Security-Policy release:
`PhoenixKitWeb.CSP`, a CSP-clean `<.input>` and `<.preview_card>`). This
updates `mix.exs`, `test/core_pin_conformance_test.exs` and AGENTS.md (a
new inline tag now calls `PhoenixKitWeb.CSP.nonce/1` directly, with no
feature detection). The lock already resolved 3.10.0, so the gate below
ran against it.

## Gate

`mix precommit` clean (compile `--warnings-as-errors`, format, credo
`--strict`, dialyzer) against the Hex deps (no `_PATH` overrides).
`mix test`: 2 doctests, 4547 tests, 0 failures.
