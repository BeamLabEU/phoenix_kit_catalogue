# Release review: v0.52.0..0.53.0 (2026-12-12 → 2026-12-20)

Written for another agent to recheck. Scope: every commit since the
`v0.52.0` tag, plus the release changes made in this pass. 0.52.1 was
bumped and given a CHANGELOG entry (commit `4175a50d`) but was **never
published or tagged**; this release folds it into 0.53.0.

## Commits reviewed

| commit | what |
|---|---|
| `c5f1b93f`, `926b2d5b`, `d84909f4` | lockfile refreshes (ends at phoenix_kit 3.13.0, phoenix_kit_ai 0.33.0, phoenix 1.8.19, LV 1.2.18) |
| `f2350b9d`, `018e0be8` | Ukrainian hour vs Russian year in unit imports; `SupplierContact` structs as specs; contact-kind validation |
| `4175a50d` | bump to 0.52.1 (unpublished) |
| `35301c72` | PDF uploads of content several file rows hold |
| `62384b6d` | `supplier_rows_failed` in the import report |
| `1d31dba5` | docs: core no longer audits the catalogue tables' shape |

The two 0.52.1 commits already had a review and a release recheck:
`dev_docs/pull_requests/2026/161-price-units-supplier-contacts/`
(`CLAUDE_REVIEW.md`, `FOLLOW_UP.md`). They were reread here, not reviewed again from scratch.

## Changes made in this pass

1. **Floor raised to `phoenix_kit >= 3.13.0 and < 4.0.0`** (user request).
   Files: `mix.exs` (pin + the reason comment),
   `test/core_pin_conformance_test.exs` (moduledoc, `@must_admit`
   now 3.13.0/3.13.1/3.14.0/3.99.9, `@must_reject` adds 3.12.0/3.12.9),
   `lib/phoenix_kit_catalogue.ex` moduledoc, `README.md` (also the
   install snippet `~> 0.53`), `AGENTS.md` (three spots). The lock already
   held 3.13.0, so `mix.lock` is unchanged.
   Reason given for the floor, verified in core (`1322309c3`, in
   `v3.12.0..v3.13.0`): core's orphan-file check honoured a module's
   `file_references/0` only for tables in `public` named `phoenix_kit_*`,
   so on a schema-prefixed host the catalogue's files (PDF library, item
   and catalogue images) could be trashed as orphans. This module declares
   `file_references/0` (`lib/phoenix_kit_catalogue.ex:70`).
   No 3.13-only API is used by `lib/`: `Storage.restore_file_into/2` and
   `Storage.Libraries.exclude_user_libraries/1` (used by `35301c72`) both
   exist in v3.12.0 already. Checked with `git grep` against both tags.

2. **Fix: same-uploader race in PDF upload**
   (`lib/phoenix_kit_catalogue/catalogue/pdf_library.ex`, `store_in_core/5`).
   The old "Race note" comment said the loser of two concurrent uploads
   of the same new bytes by the same person gets `{:error, changeset}`.
   It does not. Core's `Storage.File` changeset declares no
   `unique_constraint` for `user_file_checksum`, so the loser's insert raises
   `Ecto.ConstraintError`, and that crashed the upload. Core 3.13's
   wait-for-the-winner (`on_dedup_conflict/3`) wraps only
   `store_file_in_buckets`, not `store_file/2`. The fix rescues only that
   constraint (name ends in `user_file_checksum_index`) and only outside a
   transaction. It then re-runs `reusable_file/2` and answers the winner as
   `:existing`, the same path a later sequential upload takes. Anything
   else is re-raised with its stacktrace.
   **Not covered by an automated test.** In the Ecto sandbox the whole test
   runs inside one transaction, so the rescue re-raises by design. A test
   would need two connections outside the sandbox. Recheck by reading.
   Known leftover, in core: the loser's object, already written by
   `store_by_profile`, stays in the bucket with no row, because core
   cleans up only on `{:error, changeset}`, not on a raise.

3. **Version 0.52.1 → 0.53.0** (minor: requirement raised, plus an added
   report field). CHANGELOG: the unpublished 0.52.1 entry became the 0.53.0
   entry, with Requirements, Added (`supplier_rows_failed`) and the new
   Fixed items.

## Review findings on the commits

- `35301c72` (PDF dedup): correct. `reusable_file/2` orders by
  "already in the library" → "uploader's own" → oldest, with a uuid
  tie-break, and excludes user libraries and private libraries. `actor_uuid` cannot be nil at
  `f.user_uuid == ^actor_uuid`: `create_pdf_from_upload/3` refuses a
  nil or empty actor first. `revive_trashed_file/2` handles `:not_trashed`
  (someone else restored it) and lets `:managed` fall to the generic error.
  `store_file/2` only ever answers `{:ok, file}` or `{:error, _}` in 3.12
  and 3.13; the `{:ok, file, :duplicate}` 3-tuple is `store_file_in_buckets`
  only, so no clause is missing.
- `62384b6d` (import report): every `attach_supplier/5` branch returns
  `:ok | :skipped | :failed`, and `count_supplier_loss/2` covers all three.
  The template reads the count with `Map.get(..., 0)`, so a result map
  without the key still renders. The msgid is in `default.pot` and all six
  `.po` files, translated, and pinned in `test/gettext_test.exs`.
  `{:error, :already_linked}` still counts as `:ok`: a re-import onto an
  existing supplier link does not rewrite that link's terms. That is
  intentional and predates this range.
- `f2350b9d` / `018e0be8`: reread against the 161 FOLLOW_UP. In
  `SupplierContacts`, `Map.pop(left, field(spec, :uuid))` with a nil uuid
  pops nothing, so the spec gets a fresh uuid as before. A uuid belonging
  to another supplier is not in `known`, so it also gets a fresh one. No new
  issue found.
- `1d31dba5`: docs only. It matches AGENTS.md's "Database & migrations".

## Gate

- `mix precommit`: passed (compile `--warnings-as-errors`, format,
  `credo --strict`, dialyzer).
- `mix test`: run twice in full. Run 1 had 4576 tests and **1 failure**.
  `mix test --failed` then passed it, and run 2 had 4576 tests and 0
  failures. The failing test's name was not captured (the first run's output
  was cut to its tail), so it is an unidentified flake, most likely
  timing-dependent. If it recurs, record the seed and the test name.
- `mix hex.outdated`: everything current. `mix hex.audit`: no advisories.
- Not run: `mix phoenix_kit.release_check`. Per the project memory, its
  "Migration Version Sync" check always fails in this repo.

## What a rechecker should look at

1. `git diff v0.52.0..HEAD -- mix.exs test/core_pin_conformance_test.exs`:
   the pin is `">= 3.13.0 and < 4.0.0"` and the conformance test agrees.
2. `store_in_core/5` in `pdf_library.ex`: whether rescuing inside
   a private function that wraps a core call is acceptable, and whether
   `reusable_file/2` can miss the winner. It cannot be trashed, and a
   winner's file has `library_uuid` nil, so the user-library filter does not
   exclude it.
3. The CHANGELOG 0.53.0 entry against the diff.
4. Before publishing, check Hex. Another session (named "Phoenix_kit 3.13
   release") is releasing other PhoenixKit packages; it said it would not
   touch this repo.
