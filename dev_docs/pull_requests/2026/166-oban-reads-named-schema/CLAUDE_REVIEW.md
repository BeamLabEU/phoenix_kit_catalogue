# PR #166 — Read Oban's jobs table in the schema Oban runs in

Reviewer: Claude (Opus 5.6) · Author: @timujinne · Reviewed: 2026-12-30
State at review: **open**, head `9d85ae31`, based on main's tip (`609aecdb`),
so everything below was run on exactly what the merge gives.

## Verdict

Correct and safe to merge as is. No changes to the PR's code were needed.
One rule was added to `AGENTS.md` on main so the next read of the table does
not repeat the mistake.

## What was checked

- **The bug is real.** With main's `pdf_library.ex` both new tests fail: the
  second enqueue returns `{:ok, job}` instead of `:ok`, and the requeue
  answers `requeued: 2, skipped: 0`. With the PR all 64 tests of the file pass.
- **Read and write now agree.** `Oban.config()` is the default instance, the
  one `Oban.insert/1` and `insert_all/1` write through; `Oban.Repo` takes both
  the repo and the prefix from it. With `prefix: false` it passes no prefix and
  the search path decides, as in the insert. Core reads the table the same way
  (`PhoenixKit.Jobs.ObanStore`, the sitemap scheduler).
- **No Oban running.** `Oban.config()` raises `RuntimeError`, which the two
  `rescue` lists do not name, but neither function is reached then:
  `catalogue_pdf_queue_available?/0` has read the same config first. Should
  Oban stop between the two calls, the check now raises where the insert right
  after it already did, so the outcome is the same.
- **No other unprefixed read of the table here.** These two were the only
  queries of `oban_jobs` in `lib/`. The translation sweep's are
  `phoenix_kit_ai`'s, and the locked 0.35.0 scopes them all (see below).
- **The tests.** The schema and table are created inside the sandbox
  transaction, the file is `async: false`, and the queue is paused, so the job
  stays where the assertions look. The setup also asserts that the job is in
  the named schema and that `public.oban_jobs` is empty, so the tests cannot
  pass by reading the wrong table.

## Findings

No bugs in the change.

### NITPICK — the PERF NOTE under the new paragraph was out of date (fixed after the merge)

It says this repo "ships no migrations of its own", which stopped being true
with the module's own chain (the conclusion holds: `oban_jobs` is not this
module's table), and its example index names `oban_jobs` without a schema, which
would miss the table on the installs this PR is about. Older text, a comment
only, and in the same block the PR edits, so it was corrected on main once the
PR was merged (`af8c53ee`).

## Related, outside this PR

- **`phoenix_kit_ai` below 0.28.0** has the same fault in its translation
  dedupe (its changelog: "the same translation was billed twice"). `mix.exs`
  admits `~> 0.27`, so a named-schema host still on 0.27.x should update that
  package. The floor is left alone: only such hosts are affected, and nothing
  here needs a newer API.
- **`FileReferences.pairs/0` names its tables without a schema** in raw SQL.
  That is core's contract for `file_references/0` (bare names, found through
  the search path). On a named-schema install whose search path does not
  include the schema, the orphan query raises rather than reading a file as
  unused: core does that on purpose, so no file is at risk, but the orphan
  view does not work there. A fix belongs in core, whose built-in list has the
  same shape and is pinned to ours by `test/integration/file_references_test.exs`.

## Changed on main

- `AGENTS.md`, Landmines: read `oban_jobs` through `Oban.Repo`, never `repo()`.
- `pdf_library.ex`, after the merge: the PERF NOTE above.

## Gate

On the PR's head: `mix test` 2 doctests, 4686 tests, 0 failures;
`mix precommit` clean. Not checked: an application actually installed with
`--prefix`.
