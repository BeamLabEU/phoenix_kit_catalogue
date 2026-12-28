# PR #164 — Fix a smart rule's unit choice: name its rule and keep each row's unit its own

Reviewer: Claude (Opus 5.6) · Author: @timujinne · Reviewed: 2026-12-28
State at review: **open**, head `1931ab7b`, base `7ea15475`; merges cleanly
into main (`190dc329`). Everything below was run on that merge.

## Verdict

Correct and safe to merge as is. No changes to the PR's code were needed.

## What was checked

- **Both bugs are real**, read in the LiveView client the lock resolves to
  (`phoenix_live_view.esm.js`):
  - `pushInput` builds a change event's extra params with
    `extractMeta(inputEl.form, {}, opts.value)`: `phx-value-*` comes from the
    form, never from the field. `#item-form` has none, so the old event had
    no `uuid`; `ItemFormLive` has no catch-all clause for it, so choosing a
    unit raised `FunctionClauseError` and lost the unsaved form.
  - A field with its own `phx-change` is serialized with
    `onlyNames = [inputEl.name]`. Every row's select was called `unit`, so
    all of them were sent and the last one won. Naming the rule alone would
    not have been enough.
- **The fix reaches the handler.** `JS.push(…, value: %{uuid: …})` arrives as
  `opts.value`, which the same `extractMeta` call merges in. The field's name
  `rule_unit[uuid]` parses to `%{"rule_unit" => %{uuid => unit}}`; the
  `_unused_` marker the client may add sits beside that key, not over it.
- **The guard holds for malformed events.** `is_map_key/2` on a non-map makes
  the guard fail, so such an event falls to the new clause and is ignored.
  A unit outside the allowed list is still refused.
- **The extra names are harmless.** `rule_unit[…]` now travels with
  `validate` and `save`; nothing in this module or core reads that key.
- **No sibling of the bug.** The amount input uses `phx-blur`, a non-form
  event that does take `phx-value-*` from the element. The other fields with
  their own `phx-change` (`attach_set`, `supplier_add`, the metadata `key`)
  have unique names and need no row id.
- **No other consumer.** No sibling module checked out beside this one uses
  `catalogue_rules_picker`.

## Findings

### NITPICK — the trap was not written down (done on main)

The old tests called `render_change(view, event, params)` with hand-written
params, a shape no browser sends, so they passed over a broken select. Added
to "Landmines" in `AGENTS.md`: name the row in the command, give each row's
field its own name, and test through the element.

### Note for the release

The payload of the public component's `on_set_unit` event changes from
`%{"uuid", "unit"}` to `%{"uuid", "rule_unit" => %{uuid => unit}}`. The old
shape never arrived from a browser, so no working host breaks, but the
CHANGELOG entry should name it, as the PR asks.

## Checks

- `mix test`, full suite: 2 doctests, 4644 tests, 0 failures.
- `mix precommit` (compile, format, credo, dialyzer): passed. The PR listed
  it as pending.
- The PR's two test files against main's code: 107 tests, 7 failures, all from
  the bugs above — the same count the PR reports.
- Not done: the item page was not opened in a real browser.
