# Review fixes

- Limited primary election during incremental edits to the affected kind. Added a regression test covering an unknown deletion, addition, selection and removal after clearing the legacy summary.
- Included explicitly retained UUIDs in the equality check. A regression test swaps two identical secondary contacts by UUID and checks the returned order.
- Read both the supplier and its ordered contacts under the same transaction lock for changed and unchanged results.
- Added both year aliases and covered them in the importer tests.
- Restored the dimensions fields in the form fixture and normalized the optional core admin attribute in the snapshot comparison.

## After the Claude review (2026-12-16)

- Read a unit label in the operator's locale before the alias table, so the Ukrainian hour label no longer imports as a year. Tests cover both locales, the PRO100 resolver and the supplier cost unit.
- Accepted `SupplierContact` structs as contact specs. A regression test puts a read list back, reordered, and adds a struct.
- Ran the label round-trip test over every shipped locale and every unit, and pinned the Ukrainian hour as the only label the alias table reads differently.
- Added the hour's plural and written-out forms to the import aliases.
- Logged the supplier's name from the locked row in `supplier.contacts_updated`.
- Left as documented: a label is read by the alias table when the importing locale differs from the exporting one, and a single value written to `contact_info` of a supplier with primaries of several kinds keeps the others.

## Release recheck for 0.52.1 (2026-12-16)

- **BUG - MEDIUM** — An English import failed to recognize 16 unit labels from Estonian, Russian and Ukrainian exports. The alias table now covers them. New Ukrainian PRO100 materials files use `год.` for hours so they also work outside Ukrainian. Older files with bare `год` still need the importing locale to disambiguate the unit. A test exports, parses and plans all 19 units across every pair of shipped locales.
- **BUG - MEDIUM** — A nested map as a contact kind raised before validation. Add and replace now return a changeset error and leave stored contacts intact. Summary generation also reads string keys and honors false primary flags.
- **IMPROVEMENT - MEDIUM** — Only the ambiguous unit requires a translation lookup. The other units use the alias table directly. The activity test now edits contacts through a stale supplier struct after a rename and checks the logged name.
