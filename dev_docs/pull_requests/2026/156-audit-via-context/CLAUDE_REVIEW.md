# PR #156 — API writes: take the activity's "via" from the call's context

Reviewer: Claude (Opus 5.5) · Author: @timujinne · Reviewed: 2026-12-10
Merge: `8708366e` · Files: `lib/phoenix_kit_catalogue/api/common.ex`,
`test/phoenix_kit_catalogue/api/common_test.exs`

Read after the Codex review; its conclusions are not repeated here.

## Verdict

Correct. `write_opts/3` now writes core's `ctx.via` into every catalogue
activity entry an API handler causes, and falls back to `"api"`.

Checked against core's `PhoenixKit.API.Executor`:
- `ctx.via` is `nil` for a key, a public caller and an approved operation.
- For a live session it is the `:via` option of `execute_as/5` /
  `redeem_as/6`: `"session"` by default, `"telegram"` for a linked chat, or
  the caller's own value (validated by core as 1–64 bytes).
- `build_ctx/1` hands it through `context_from/1`, so `Map.get(ctx, :via)` is
  the right read.
- Core added `ctx.via` in v2.64.0 (`ecdd99a1a`). Every core the 3.10.0 floor
  admits has it.

Every handler builds its opts through `write_opts/3`, so no handler kept its
own `"via" => "api"`. The trash provenance stamps in `Trash` / `Shared` also
use a `"via"` key, but that is unrelated data in `data["_trash"]`.

## Findings

### IMPROVEMENT - MEDIUM — docs still said every API write is `via: "api"` (fixed)

Four places described the metadata as it was before the PR:
- `AGENTS.md` (shop API rules);
- `dev_docs/guides/2026-10-13-api-tools.md`, twice (the activity section and
  `trash_category_outcome/2`);
- the `@doc` of `API.Attributes.apply_to_item/3`.

A reader would expect `"api"` on an assistant's write and miss the
distinction the PR exists for. All four now say the value is core's `ctx.via`
for a live session and `"api"` otherwise. The guide also notes that
`key_prefix` is `nil` without a key.

### NITPICK — the code comment misdescribed core's values (fixed)

The comment on `via/1` said `ctx.via` is `"agent"` for a confirmed assistant
write, and that "an older core sends none". In fact:
- core's default for a session is `"session"`, and `"agent"` is only one
  caller's choice;
- no core the floor admits lacks the field.

The comment now gives core's actual contract.

### Test gap — only the unit level pinned `via` (fixed)

`common_test.exs` checks the opts `write_opts/3` returns. Nothing checked
that a handler's activity entry carries the value. Added a test to
`create_products_test.exs`: a `kind: :user` actor with `via: "agent"` logs
`item.created` with `via: "agent"` and `key_prefix: nil`.

## Not changed

- A session write stores `"key_prefix" => nil` in the metadata. Dropping the
  key when it is nil would be tidier. But core's own `api.request` entry
  writes the field the same way, and readers already tolerate it. Left as is.
- An operation approved from the queue logs `"api"` even when a session asked
  for it. That is core's contract (`ctx.via` is `nil` there), and
  `approved_by_uuid` already marks those entries.

## Validation

- `mix test test/phoenix_kit_catalogue/api/`: 280 tests, 0 failures.
- Full gate: see the commit that adds this file.
