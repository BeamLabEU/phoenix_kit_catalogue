# PR #163 — Item form hints, failed supplier rows in the import report; import, export, PDF library and translation fixes

- **Author:** Max Don (`mdon`)
- **Reviewer:** Claude
- **Date:** 2026-12-27
- **Reviewed at:** `2572c86e`, merged with `main` at `9df071b0`

## Verdict

Good to merge with the fixes below, which land with the merge. The design
decisions (`dev_docs/plans/2026-12-26-design-decisions.md`) hold up against
the code, with one gap in C4 and one in C2.

The branch conflicted with `main` in `test/web/extension_slot_test.exs` only:
both sides had added the same `phx-click` / `phx-target` normalization.
`main`'s was kept.

## Findings

### BUG - MEDIUM: a CRM refusal still crashed the import (fixed)

`import/executor.ex`, `resolve_via_crm/6`. C4 says any phase-1 failure other
than the prechecked ones ends in "nothing was imported". That held only when
the refused name was the last thing phase 1 did. `resolve_or_create_company/3`
rolls its own transaction back, which aborts phase 1's, so the next name's
query raised `DBConnection.ConnectionError` ("transaction rolling back") and
the task crashed. A refused company followed by any other name was enough.

**Fix:** `or_stop_phase1/1` rolls phase 1 back as soon as a function that
rolled back itself refuses, so `execute/4` gets `{:error, reason}` and reports
it. The same guard covers `create_category/2` after a valid precheck. The
PR's test only read `phase1_failed_result/0`; a new one runs the import
against a refusing CRM.

### BUG - MEDIUM: Export disconnected its own page (fixed)

`web/export_live.ex`. LiveView's JS treats a native submit without
`phx-submit` as a navigation and calls `unload()`, which destroys the views
and closes the socket (`isUnloadableFormSubmit` in `dom.ts`). A download does
not navigate, so the page stayed on screen but dead: a second export with
another selection posted the old one until a reload. The plain link before
this PR had the same problem on a click on its text.

**Fix:** `target="_blank"` on the form, which LiveView exempts. Pinned as an
attribute; the behaviour was read in LiveView's source, not run in a browser.

### BUG - MEDIUM: the shop API still ignored bare language codes (fixed)

`api/presenter.ex`. The PR widened the language-code pattern to accept `ru`
and `ja` in `Slugs` and `TranslationStatus`, but the third copy was left at
`xx-YY`. A bare-code translation whose language is not currently enabled was
therefore left out of the shop API's `translations`.

**Fix:** same pattern there, with `test/phoenix_kit_catalogue/api/presenter_test.exs`.

### BUG - MEDIUM: a NUL byte in the PDF search raised (fixed)

`catalogue/pdf_library.ex`, `by_filename/2`. The search moved from memory into
SQL, where Postgres refuses `0x00`, so `?search=%00` raised
`Postgrex.Error` in `handle_url_state`: the crash-and-reload loop AGENTS.md
warns about for URL values.

**Fix:** NUL bytes are dropped from the needle.

## Not fixed

- **NITPICK: `Catalogue.search_items/2` raises on a NUL byte too.** Older than
  this PR. Worth one shared fix for every search, not a second local one.
  *(Fixed since, in 0.54.0: `Helpers.sanitize_like/1` drops it for all.)*
- **NITPICK: the sweep is not seeded when the module is enabled at runtime.**
  The boot seed now also needs the module enabled. A waiting tick survives a
  disable (each tick schedules the next before it stops), so only a host with
  no waiting tick that boots disabled needs a restart or a settings save.
- **NITPICK: "Translate all missing" has no cap on conflicts.** Rows someone
  else queued do not count towards the batch, so a click can ask about every
  one of them in turn. Deliberate, and cheap per row.

## Checked and found sound

- PDF upload and delete take the same advisory lock, keyed on the file uuid;
  upload re-reads the file under it, and stores the bytes outside it.
- `fits_column?/2` with exponents, 27- and 40-digit numbers, NaN and Inf: a
  row error or a changeset error, never a raise.
- Over-long supplier and manufacturer names without CRM skip that name only.
- Column-mode duplicate detection uses the executor's own category lookup.
- `per_page: :all` and `conflict?: true` are real contracts of
  `TranslationStatus` and `phoenix_kit_ai`.
- `Extensions` refuses extension keys of both language shapes, so widening the
  pattern cannot read a namespace as a language.
