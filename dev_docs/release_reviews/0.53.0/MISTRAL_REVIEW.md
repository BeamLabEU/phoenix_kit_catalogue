# Release recheck: 0.53.0 (2026-12-20)

An independent recheck of the prepared 0.53.0, written after
`CLAUDE_REVIEW.md` in this folder. Scope: every commit in `v0.52.0..HEAD`,
read against that review, which this pass confirms rather than repeats.
State at recheck time: version bumped (`0464c371`) and pushed, **not
published** (`mix hex.info` still shows 0.52.0, 2026-12-12, as latest) and
**not tagged** (newest tag `v0.52.0`).

## Gate (all run in this pass)

- `mix test`, random seed: 2 doctests, 4576 tests, **0 failures** (119.8s).
- `mix test --seed 0`: 2 doctests, 4576 tests, **0 failures** (113.0s).
- `mix compile --warnings-as-errors`: clean.
- `mix quality.ci` (`format --check-formatted` + `credo --strict` +
  dialyzer): clean — credo reports no issues over 421 files, dialyzer 0
  errors (16 skipped per `.dialyzer_ignore.exs`).
- `mix hex.outdated`: every dependency up-to-date. `mix hex.audit`: no
  retired or advisory packages.

The flake `CLAUDE_REVIEW.md` saw (one failure in one of two runs, test name
not captured) did not reproduce in either run here. It remains
unidentified; if it recurs, record the seed and the test name.

## What was verified (the places a recheck could find a real bug)

1. `reusable_file/2` piped through
   `Storage.Libraries.exclude_user_libraries/1`. The worry would be SQL
   NULL semantics: `library_uuid NOT IN (subquery)` filters a NULL row out
   whenever the subquery returns any row. Moot — core V202 made
   `phoenix_kit_files.library_uuid` NOT NULL with a column DEFAULT of the
   Media library uuid, and `Storage.build_file_attrs/8` names no library,
   so every stored file lands in Media; the filter excludes only user and
   private libraries. Verified in `deps/phoenix_kit` (`v202.ex`,
   `schemas/file.ex`, `storage.ex`).
2. `same_upload_conflict?/1` matches the constraint name with
   `ends_with?("user_file_checksum_index")`. Safe under a schema prefix
   because core caps the prefix at 20 bytes
   (`helpers.ex`: `@max_prefix_bytes = 63 - 1 - 42`) precisely so the
   42-byte embedded index name never hits Postgres's 63-byte truncation.
3. `attach_supplier/5` answers exactly `:ok | :skipped | :failed` across
   all four of its clauses, and `count_supplier_loss/2` is total over the
   three — no crash path inside the import loop. `{:error,
   :already_linked}` counting as `:ok` is the pre-existing intentional
   reading (the link exists; its terms are not rewritten).
4. Every read of `@unit_aliases` goes through `aliased_unit/1`
   (`normalize_unit/2`, `resolve_pro100_unit/1`, the supplier cost unit);
   the locale lookup happens only for the bare `"год"`, and
   `test/import/mapper_test.exs` pins `"год"` as the only label two
   shipped locales read differently.
5. Gettext: the new msgid is in `default.pot` and all six `.po` files,
   translated in each, and pinned in `test/gettext_test.exs`.
6. CHANGELOG 0.53.0 against the diff: every Added/Fixed/Changed item maps
   to a commit in the range. The claims check out — "19 units" (11 goods +
   8 service in `schemas/item.ex`), "six shipped languages" (`priv/gettext`:
   de, en, et, fr, ru, uk), `import.completed` carries
   `supplier_rows_failed` (`log_import_completed/2`), and the 3.13.0 floor
   is stated consistently in `mix.exs`, `README.md`, `AGENTS.md`,
   `lib/phoenix_kit_catalogue.ex` and
   `test/core_pin_conformance_test.exs`; the README install snippet reads
   `~> 0.53`.
7. The dev_docs reorganization (`52c5231f`): `git grep` for every old path
   (`baselines/`, `adr/`, `design/`, `sweep_*`, `followup_*`,
   `WEEK_REVIEW_*`, `QUALITY_SWEEP_*`, the four undated guides,
   `phase1.md`) finds no stale link in `CHANGELOG.md`, `mix.exs`, `lib/`,
   `test/` or `dev_docs/`. The single hit is a path inside the
   `phoenix_kit_crm` repo, not this one.
8. The `supplier_contacts.ex` refactor read for equivalence: `field/2`
   reads atom keys, string keys and structs; `Map.pop(left, nil)` pops
   nothing, so a spec without a uuid still gets a fresh one;
   `spec_attrs/1` never carries `:uuid`, so `add_supplier_contact/3` still
   ignores a caller-supplied uuid as before; `contact_summary/1` now
   excludes `"false"` primaries and accepts string keys, pinned by test.

## Findings

No defect found in the range. Nothing was fixed in this pass; the only
changes are this file and the CHANGELOG Review line naming it.

## Left as it is (deliberately)

- `store_in_core/5`'s rescue cannot be exercised under the Ecto sandbox:
  every DB test runs inside a transaction, and the rescue re-raises there
  by design. A test would need two unboxed connections and a deterministic
  unique-index race. Rechecked by reading, as `CLAUDE_REVIEW.md`
  concluded. The core-side leftover it notes (the loser's already-written
  object stays in the bucket with no row) belongs to core, not this repo.
- The unidentified flake from the earlier pass: two more full runs green
  here; there is nothing to fix without a reproduction.

## Release state

Prepared and pushed: version 0.53.0, CHANGELOG entry dated 2026-12-20,
floor `phoenix_kit >= 3.13.0 and < 4.0.0`. Not published, not tagged.
Release procedure steps 4–5 (`mix hex.publish`, then the `v0.53.0` tag in
the v-prefixed form and its push) remain and need the maintainer's
explicit go-ahead.
