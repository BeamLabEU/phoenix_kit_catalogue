# PR #165 — Keep unsaved rules, suppliers and a staged move across a reconnect

Reviewer: Claude (Opus 5.6) · Author: @timujinne · Reviewed: 2026-12-29
State at review: **open**, head `345c3ca0`; merges cleanly into main
(`3528c956`). Everything below was run on that merge.

## Verdict

Correct and safe to merge as is. No changes to the PR's code were needed.
It covers three of the six places where the form holds unsaved state in
memory only; the other three are listed below. One bug found next to it was
already on main and is fixed there.

## What was checked

- **The event is the one LiveView sends.** In the client the lock resolves
  to, `pushFormRecovery` prefers `phx-auto-recover` over `phx-change` and
  serializes the whole form (it picks an input with no `phx-change` of its
  own, so the unit select cannot narrow the payload to one name).
- **`_unused_` keys.** For `rule_value[uuid]` the client writes
  `rule_value[_unused_uuid]`, inside the same map. Rules are read by
  `rule_order` and supplier values by a fixed key list, so these are ignored.
- **An untouched form replays nothing.** The base and the page go through the
  same canonical text. A saved rule with a NULL unit is no exception: the
  form loads it as `percent` before the base is taken.
- **An untouched location is not staged back.** `recover[location]` carries
  the staged target only, empty when nothing is staged, so an item moved
  elsewhere meanwhile stays where it was moved.
- **The payload stays inside the form's own gates.** Suppliers go through
  `SupplierDraft`, rules through the candidate list and allowed units, the
  place through a freshly read tree. Nothing is written before Save.
- **The base after a stay-save** is retaken once the rows are reloaded; what
  failed to save stays in the draft and is still seen as a change.
- **The public component.** `catalogue_rules_picker` now puts `rule_order`,
  `rule_on`, `rule_shown` and `rule_value` into its host's form; its events
  keep their payloads, with `mark` added only to a redrawn field.

## Findings

### BUG - MEDIUM — a dependency quantity could land on another target (already on main; fixed there)

The Dependencies rows are a form of their own, which LiveView recovers
through `dependency_change`. Its rows were keyed by position (`"1"`, `"2"`).
If the list was changed elsewhere while the connection was down, a quantity
typed for one target was applied to whatever now had that position, and Save
wrote it: the conflict check compares with the freshly mounted list and sees
nothing wrong. Reproduced: 8 typed for one item was saved on another.

`DependencyDraft` now keys a row by its target's uuid (`<uuid>-2` for a
target an old list holds twice). Tests: `test/web/dependency_draft_test.exs`,
`test/web/item_dependencies_form_test.exs`.

### IMPROVEMENT - MEDIUM — three more kinds of staged state are still lost (not fixed)

The same silent loss the PR describes, not named in its "Not covered" list:

- **Dependencies**: rows added, removed or reordered. Reproduced for a
  removed row, which is back after the reconnect. Typed values of rows that
  still exist do survive.
- **Attribute sets**: `staged_set_uuids` and `staged_selections`. Read in the
  code.
- **Metadata fields** added or removed with the picker: the value is in the
  payload, but `Metadata.absorb_params/2` takes only fields already attached.
  Reproduced for an added field.

None is a regression, and `ItemFormRecovery` is the place to add them (the
dependencies sit outside `#item-form`, so their draft would travel in a
hidden field like the suppliers'). Left to a follow-up: each needs its own
answer to "changed here and elsewhere", and this PR is complete without them.

### NITPICK — `redrawn/2` collects marks for `_unused_` keys (not fixed)

It walks `params["rule_unit"]` directly, so `rule_unit:_unused_<uuid>` gets a
mark on a reconnect. No field has that name, so nothing is drawn anew;
walking `rule_order` would avoid it.

The limits the PR lists itself were read and accepted.

## Checks

- `mix test` on the merge, full suite: 2 doctests, 4682 tests, 0 failures.
- `mix precommit` on the merge: passed.
- Not run in a browser; the focus and blur behaviour rests on the PR's own
  Chromium checks.
