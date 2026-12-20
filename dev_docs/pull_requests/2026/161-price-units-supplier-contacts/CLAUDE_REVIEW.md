# PR #161 — Add day/week/month/year price units and a supplier contacts table (V8)

Reviewer: Claude (Fable 5.2) · Author: @mdon · Reviewed: 2026-12-16
State at review: **merged** 2026-11-28 as `26cdb224` (head `c4194cff`, base
`aa84d5d6`), shipped since v0.51.0. Reviewed as the code stands on main
(`c5f1b93f`), which includes the merge's own fixes and `0af676b1`.

Read first, so nothing here repeats them: `CODEX_REVIEW.md` in this
directory and the supplier-contact and price-unit parts of
`dev_docs/release_reviews/0.51.0/CLAUDE_REVIEW.md`.

## Verdict

Two defects were left, both fixed here with tests. One came from the
merge's own review fix, not from the PR's head.

## Findings

### BUG - MEDIUM — the Ukrainian hour imported as a year

`import/mapper.ex`

The merge added `"год" => "year"` so the Russian option label "Год" would
stop importing as a piece. `год` is also the label this module ships for
`hour` in Ukrainian (`msgid "h"` → `год`, since #146). The alias table has
no language, so from v0.51.0:

- A PRO100 export made under the Ukrainian locale writes an hourly service
  as `год` (`Export.Pro100` writes `Item.unit_label/1`). Importing that
  file back resolved it to `year` through `resolve_pro100_unit/1`. The sync
  plan then offered `hour → year` as a change, with no "unrecognized unit"
  flag, because the label was now known.
- The Universal wizard preselected `year` for a `год` column value. The
  operator can change it on the mapping step, but the default was wrong
  for every Ukrainian file.

Before the merge the same label became `piece` (Universal) or was reported
as unrecognized (PRO100). That was wrong too, but it was visible.

**Fix.** A label is looked up in the unit labels of the current Gettext
locale first, then in the alias table (`Mapper.aliased_unit/1`). It is
used by `normalize_unit/2`, `resolve_pro100_unit/1` and the supplier cost
unit. Under `uk`, `год` is an hour; under `ru` and every other locale it
stays a year, so the merge's fix still holds. Both plans are built in the
LiveView process, where core has set the locale. `год.` with its full stop
is now an hour in the table itself: Russian abbreviates the year `г.`.

### BUG - MEDIUM — contacts handed back as they were read crashed

`catalogue/supplier_contacts.ex`

`put_supplier_contacts(s, Enum.reverse(s.contacts))` raised
`Protocol.UndefinedError`: `atomize/1` ran `Map.new/2` over each spec, and
a `SupplierContact` struct is not enumerable. `add_supplier_contact/3`
with a struct raised the same way. The type was `map()`, which a struct
satisfies, and reading the list, changing it and putting it back is the
obvious call for a host, since the module has no editor of its own.
Nothing was written; the raise was inside the transaction.

**Fix.** `atomize/1` takes a struct through `Map.from_struct/1`. A contact
put back keeps its uuid, as a map carrying `:uuid` does. The `spec` type
and its doc say so.

### IMPROVEMENT - MEDIUM — the label round-trip test skipped Ukrainian and the goods units

`test/import/mapper_test.exs`

"translated labels of the new units round-trip" listed `et ru de fr` and
thirteen unit codes by hand. Ukrainian was added in #146 and never joined
the list, which is how the clash above went unseen. Run over every shipped
locale and every unit, the test failed for 16 labels: 10 in `uk`, 5 in `ru`
(`комплект`, `пара`, `лист`, `м²`, `пог.м`) and `komplekt` in `et`. All but
the Ukrainian hour became `piece`, and all of those predate this PR.

**Fix.** The locale-first lookup makes every one of them round-trip under
the locale that wrote it, without an alias each. The test now takes its
locales from `priv/gettext` and its units from `Item.allowed_units/0`, and
checks `resolve_pro100_unit/1` as well. A second test pins the Ukrainian
hour as the only label the alias table reads differently from a locale,
so the next such clash is a decision.

### IMPROVEMENT - MEDIUM — the hour had none of the forms the new time units got

`import/mapper.ex`

The PR gave day, week, month and year their plurals and written-out names
in every locale (`days`, `Wochen`, `месяцев`, `années`). `hour`, the time
unit from #140, still knew only `h`, `tund`, `tundi`, `ч`, `час` and
`std.`; `hours`, `Stunden`, `heures`, `часов` and `година` became `piece`.

**Fix.** Added `hours`, `tunnid`, `часа`, `часов`, `stunde`, `stunden`,
`heure`, `heures`, `год.`, `година`, `години`, `годин`, with a test.

### NITPICK — the contacts activity entry named the supplier from the caller's copy

`catalogue/supplier_contacts.ex`

`supplier.contacts_updated` logged `supplier.name` from the struct the
caller passed, which can predate a rename. **Fix.** It logs the name of
the row read under the lock.

## Not changed, on record

- **Across locales the alias table still decides.** A Ukrainian file with
  `год` imported by an operator working in Russian, Estonian or English is
  read as a year. The file does not say its language, and the Universal
  mapping step shows the value and its target before anything is written.
  The goods labels above likewise still become `piece` when the importing
  locale differs from the exporting one. Adding every locale's labels to
  the table would close that, but each addition can clash the way `год`
  did, so it should be done label by label.
- **A single value written to `contact_info` of a supplier with primaries
  of several kinds can be a silent no-op.** With primaries "Mari" and
  `a@b.c` the column reads `Mari, a@b.c`. Writing `a@b.c` to drop the
  person classifies as an email that is already the primary, changes
  nothing and answers `{:ok, _}` with the column still `Mari, a@b.c`. This
  is the documented rule ("a supplier with primaries of several kinds
  keeps the other kinds' primaries") and a test pins it. It is reachable
  only by a host that uses both the contact functions and the free-text
  column. Whether such a write should instead replace the summary is a
  product decision.
- **Repeated legacy writes of alternating kinds leave the old values as
  secondary contacts** (email, then phone, then another email gives three
  rows), while a write of the same kind overwrites the primary's value.
  No data is lost and nothing reads the secondaries today.

## Checked and found correct

- **Units are single-sourced.** `Item.allowed_units/0` feeds the API
  schema, the supplier row's `cost_unit`, the import's unit select and
  `Units`; there is no CHECK on `unit` to extend. `Units.convert/5`
  answers `:not_convertible` between time units, as the comment in `Item`
  promises.
- **Every shipped label of the four new units has an alias.** Abbreviated
  and option labels, in all six locales, checked against the `.po` files.
- **Contact edits.** Every writer locks the supplier row before it reads
  the contacts. `replace!/2` deletes before it inserts, so the
  primary-per-kind index never sees a transient second primary. A refusal
  is returned, not rolled back.
- **The legacy path.** `create_supplier/2` and `update_supplier/3` reach
  it only for a valid changeset that changes `contact_info`. A multi-line
  value stays one `other` contact and reads back unchanged. The import's
  supplier creation goes through `create_supplier/2`.
- **V8.** Idempotent, FK cascades on the supplier's hard delete, the
  partial unique index matches `unique_constraint/3`, and the backfill
  skips any supplier that has a contact row.
- **Resolve.** `list_all` and `resolve_many` batch the primaries in one
  query. `""` cannot shadow a web-address contact as `website`: the
  changeset casts it to `nil`.
- **Gettext.** The six kind labels and eight unit labels are translated in
  all five non-English locales.
