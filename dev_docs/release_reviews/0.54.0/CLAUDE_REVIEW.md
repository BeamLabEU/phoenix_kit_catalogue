# Release review: 0.54.0

- **Reviewer:** Claude
- **Date:** 2026-12-27
- **Range:** `v0.53.0..a79fc224` (PR #163, its review fixes, the built-in
  `JSON` change, dependency updates). The fixes below land in the commit that
  adds this file.

## Verdict

Ready for a second reviewer. Seven bugs and four smaller points were found and
fixed; nothing known is left that should hold the release. Not published and
not tagged.

## Fixed

### BUG - HIGH: a rule value that does not save created or saved the item anyway

`web/item_form_live.ex`. Rules are written after the item. A value the rule's
changeset refuses (`-5`) answered with that changeset, and the save's
last clause put it in the form as the item's own. On an edit the item was
saved without its rules; on a new item it existed already, so another Save
created a second one. Older than this release. `check_rule_values/1` now runs
before anything is written.

### BUG - MEDIUM: the new column check raised on a very large number

`schemas/item.ex`, `column_digits_error/2`, new in PR #163. It rounded before
comparing, and `Decimal.round/2` raises when the result has more digits than
its precision. `1e400` in a price crashed the item form and the import's
confirm step. The size is compared first now. (The PR #163 review tried
40-digit numbers, which fit the precision.)

### BUG - MEDIUM: smart rule values had no column check

`schemas/catalogue_rule.ex`. `value` is `numeric(12,4)`; 100000000 raised
`Postgrex.Error` on save. Same check as the item's `default_value`.

### BUG - MEDIUM: the PDF upload relied on rescued queries inside a transaction

`catalogue/pdf_library.ex`, new in PR #163. The file lock put the job enqueue
and the activity entry inside a transaction. Both are written to carry on
after a failed statement (an `oban_jobs` that cannot be read, a refused
activity insert), which a transaction does not allow: the upload would have
failed with them. They also ran before the library entry existed, so an upload
with no queue never logged `pdf.extraction_failed`. Both now follow the commit.

### BUG - MEDIUM: a NUL byte still raised in the other searches

`catalogue/helpers.ex`. The PR #163 review fixed the PDF filename search and
left the rest. `sanitize_like/1` drops NUL bytes for all of them, and the PDF
content search uses it instead of a copy of its own.

### BUG - MEDIUM: the sweep did not start when the module was enabled

`phoenix_kit_catalogue.ex`. The boot seed skips a disabled module, so a host
that booted with it off needed a restart. `enable_system/0` seeds it.

### BUG - MEDIUM: a second delete of one PDF entry raised

`catalogue/pdf_library.ex`. It waited for the lock, then raised
`Ecto.StaleEntryError`. It answers a changeset error now.

### IMPROVEMENT - MEDIUM: category order fixed in two places of five

The category tie-break was added to the export and the paged listing.
`list_items/1`, `list_items_for_catalogue/2` and the search order still
interleaved two categories at one position.

### NITPICKs, fixed

- An import that stopped before any row was reported as "Row 0: ...".
- "Retry stuck" left a failed row reading "failed" until its job started.
- A comment still told operators to upload the file again.

## Not fixed

- An import stopped in phase 1 is logged as `import.completed` with one error
  and no items. The Events page shows it; the name could be better.
- "Queue all" on the Translations page asks about each row someone else has
  queued, with no cap. One cheap query a row; see the PR #163 review.

## Checked and found sound

- Every `Jason` call is gone from `lib/`. `Json.encode_pretty!/1`,
  `sweep_ready/1` and `conflict?: true` are in the installed core and AI
  packages.
- Language-code patterns: all four copies accept `xx` and `xx-YY`.
- The export POST carries the CSRF token, and both route sets have it.
- `load_more` with rows added or removed meanwhile neither repeats nor loses
  a row on screen.

## How it was tested

`mix precommit` and the whole suite, run as six partitions. New tests cover
each fix except the comment. Not tested in a browser, and
not against a host with Oban running outside its testing mode.

## Second pass: the fixes in `f865828d`

Checked against `MISTRAL_REVIEW.md` and the diff. Both declared constraint
names match the names in the database. Two points fixed in the commit that adds
this section, both in `web/item_form_live.ex`:

- **BUG - MEDIUM: a new item whose rules failed lost everything else staged.**
  The save went to the edit form without writing the suppliers, dependencies
  and attributes or naming the upload folder, and the message named only the
  rules. They are written now, and every failure is in the one message.
- **NITPICK: a refusal's message outlived the Save that fixed it.** "Nothing
  was saved" stayed beside "Item updated."; a successful save clears it.
