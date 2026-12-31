# PR #167 — Read the migration version through core's ModuleChain

Reviewer: Claude (Opus 5.6) · Author: @mdon · Reviewed: 2026-12-31
State at review: **open**, head `71c7c4a9`, based on main's tip (`869fb79d`).
Read against core `main` at `bac482e70`.

> **Update, same day:** closed by the author and folded into #168, which is
> merged with core 3.15.0 as the floor. See "After core 3.15.0" at the end.

## Verdict

The change is correct. **Do not merge yet:** `PhoenixKit.Migrations.ModuleChain`
is on core's `main` only. Hex 3.14.1, the newest release, does not have it, so
after a merge this repository would not compile from Hex and could not be
released. The PR says the same.

## What was checked

- **The risk is real and is removed.** The old `migrated_version_runtime/1`
  answered `0` for `{:error, _}` and for any exception but `ArgumentError`. Core
  now gets a raise, and its `Migrations.Modules.describe/2` reports a raising
  coordinator as unreadable instead of planning a migration from V1.
- **Same answers for every marker.** Core's parser with
  `marker_prefix: "pkc_schema:"` and the default `unmarked_version: 0` gives what
  `marker_to_version/1` gave: a missing table, no comment, a foreign comment, a
  negative or trailing-space number all read `0`.
- **`guarded_constraint/4`** is the same check under another dollar quote. Core's
  version also validates the identifiers, and every constraint name in the
  chain passes (the suite builds and runs all of them).
- **Prefix rules** are now core's: lower case and a length cap. A prefix they
  refuse is one core's own install refuses, so no install is locked out.
- **The one other caller**, `API.Common.ensure_schema/1`, turns
  `UnreadableError` back into "could not confirm" and refuses, as before.

## Findings

### IMPROVEMENT - MEDIUM — the new tests would never run after the merge (open, for the merge)

`migrations_version_test.exs` is tagged `:needs_unreleased_core`, and
`test_helper.exs` excludes that tag. The tag protects nothing: `lib/` itself
does not compile without `ModuleChain`, so any core that can run the suite can
run these tests. Merged as it is, the ten tests that prove an installed site
still reads the same version are skipped in every default run. Remove the tag
and the `exclude` line in the merge, together with the floor. With
`--include needs_unreleased_core` all ten pass.

### BUG - MEDIUM — the shop API's version check ignored the install's schema (already on main, fixed there)

Not from this PR, but on the line it edits. `ensure_schema/0` called
`migrated_version_runtime()` with no prefix, which reads `public`. On an install
made with `--prefix` there is no such table there, so the version read `0` and
`create_products`, `update_products` and `upsert_categories` refused every call
with "Could not confirm the catalogue database schema version". Fixed on main:
the reader gets `config :phoenix_kit, prefix:`, with a test that fails without
the fix.

**This PR now conflicts with main in `api/common.ex`.** Keep both sides:

```elixir
defp applied_schema_version do
  prefix =
    case Application.get_env(:phoenix_kit, :prefix) do
      prefix when is_binary(prefix) and prefix != "" -> prefix
      _none -> "public"
    end

  PhoenixKitCatalogue.Migrations.migrated_version_runtime(prefix: prefix)
rescue
  PhoenixKit.Migrations.ModuleChain.UnreadableError -> 0
end
```

### NITPICK — the test helper's rescue list does not name the new error (open)

`test_helper.exs` turns `DBConnection.ConnectionError` and `Postgrex.Error` into
"integration tests will be excluded". A connection lost exactly at the version
read now arrives as `UnreadableError` and stops the run instead. Rare, and it
fails loudly, so it is only noted.

## To merge

1. Core publishes a release with `ModuleChain`.
2. Raise the floor in `mix.exs`, `test/core_pin_conformance_test.exs` and
   `AGENTS.md`; `mix deps.update phoenix_kit`.
3. Resolve the conflict above; drop the `:needs_unreleased_core` tag and exclude.
4. `mix precommit` and `mix test` with no `_PATH` variable set.

## Gate

Run on this PR and #168 merged together onto `869fb79d`, with core from its
`main`, the tagged tests included: 2 doctests, 4696 tests, 1 failure. The failure
is the item-form snapshot, explained in the #168 review; it is core's markup.
`mix compile --warnings-as-errors` is clean. `mix precommit` was not run on the
PR itself. The conflict resolution above was run separately: `common_test.exs`
and `migrations_version_test.exs` pass with it.

Main, with the fix: `mix precommit` is clean. The full suite (2 doctests, 4687
tests) had one failure, a race in `import_live_execute_test.exs`: a one-row
import could finish before the test read its task. The test now waits for the
import step instead, and the file passes on repeated runs.

## After core 3.15.0

Core 3.15.0 (2026-12-31) has `ModuleChain`. The fold in #168 keeps both sides of
the conflict as described above. On main, after the merge:

- the ten version tests run in every default run (tag and exclude removed);
- the test helper's rescue list names `UnreadableError`;
- `AGENTS.md` says why the error must not be rescued into a number.

Nothing from this review is open.
