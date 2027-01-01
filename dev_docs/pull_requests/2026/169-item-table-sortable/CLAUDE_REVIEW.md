# PR #169 — Give the item table a stable id and use core's sortable_tbody

Reviewer: Claude (Opus 5.6) · Author: @mdon · Reviewed: 2027-01-01
Head `c0ee051c`, merged into main with the fixes below.

## Verdict

Good to merge. The swap to core's `<.sortable_tbody>` keeps the wiring a
reorderable table had. One thing needed fixing: the newly required `id` is a
runtime break, and the README still showed a call without it.

## What was checked

- **Attributes.** Core 3.15.0's `sortable_tbody` renders the same hook, event,
  item selector, handle, group and scope attributes. Its `scope_attrs/1` does
  what the removed `build_reorder_scope_attrs/1` did, `nil` becoming `""`
  included. `data-sortable-hide-source` goes through its global attributes.
- **Turning reorder on or off while the page is open.** The body used to gain
  or lose its id with `on_reorder`; now it keeps the id and is patched in
  place. LiveView 1.2.18 (the locked version) mounts a hook added to a patched
  element and destroys a removed one (`view.ts`, `performPatch`), so this
  works. Read in the source, not tried in a browser.
- **Ids.** `"<id>-tbody"` does not collide with the card container's
  `"<id>-cards"`.
- **Callers.** The catalogue page's search results pass an id.
  `party_items_table/1` defaults to `"party-items"`, and CRM, which shows two
  of them on one page, passes a different id to each. No caller in this
  package sets `on_reorder` on `item_table/1`.

## Findings

### IMPROVEMENT - MEDIUM — a call without `id` raises, and the README showed one (fixed)

The PR says a host without an `id` gets a compile-time warning. It also gets a
`KeyError` when the table renders: the `nil` default is gone and the template
reads `@id`. Such a call worked before, and the README's "Minimal" example was
one. Requiring the id is right (without one, two tables would share a body id),
so the requirement stays and the docs now state it:

- the README example passes an `id`, and the text says it is required;
- so does the `view_mode_toggle/1` example in `components.ex`;
- a test in `components_test.exs` checks that every `<.item_table>` example in
  both files has one.

**For the release:** the CHANGELOG entry should tell hosts that
`<.item_table>` now needs an `id`.

### NITPICK — a guard left without a purpose (fixed)

`{if @id, do: table_fit(), else: %{}}` was for tables without an id. It is now
`{table_fit()}`, as on the other list tables.

## Validation

On main with the PR and the fixes, against phoenix_kit 3.15.0 from Hex:

- `mix precommit`: passed.
- `mix test`, in three partitions on separate databases: 2 doctests, 4721
  tests, 1 failure. It was in `edge_cases_test.exs`: Postgres reported a
  cancelled statement in `setup`, while the machine was heavily loaded. That
  file then passed three times out of three; the full suite was not repeated.
