# PR #168 — Use core components in place of hand-built ones

Reviewer: Claude (Opus 5.6) · Author: @mdon · Reviewed: 2026-12-31
State at review: **open**, head `dd6282ab`, based on main's tip (`869fb79d`).
Read against core `main` at `bac482e70`.

> **Update, same day:** core 3.15.0 is out, the floor is raised to it and this
> PR is merged. See "After core 3.15.0" at the end.

## Verdict

No bugs found. **Do not merge yet:** `<.drag_handle>` and `load_more`'s
`has_more` / `target` are not in Hex 3.14.1, so main would stop compiling from
Hex. The PR says the same.

## What was checked

- **Auto-load in the item selector.** This was the riskiest swap: the colocated
  hook existed because core's once pushed to the root LiveView, which crashed
  hosts. Core's `InfiniteScroll` now goes through `pushToOwner`, which finds the
  nearest LiveComponent and stops at a nested LiveView. That is already so in
  the released 3.14.1. The guard, the 2 s watchdog, the 200px margin and the
  cursor rule are the same code. The cursor is passed explicitly, so drilling
  into a catalogue still re-arms it when the page length does not change.
- **Decimal text.** `Number.format_decimal/1` prints what
  `normalize |> to_string(:normal)` printed for every Decimal. This matters for
  the JSON export and the shop API. `nil` never reaches the calls that must
  return `nil`.
- **Sortable lists.** Ids, events, item selector, handle and `data-id` are the
  same, and both handlers still check the posted ids against their own list.
- **Price history** is a core `<.modal>` inside the item form. It has no fields,
  so the close guard and Enter do not involve the form. It has an id of its own.
- **Search results table.** Fitting hides columns by position, so header and
  rows must have the same cells: checked with the `list_chrome_test.exs` helper,
  they line up.
- **Translations.** "Load more" and "Drag to reorder" now come from core's
  catalogue, which has them in ru, et, uk, de and fr. The last two were empty
  here, so German and French gain a translation.
- **Item form snapshot.** It fails under core `main`. Regenerated in a scratch
  tree, it differs in two places, both core's upload markup
  (`data-pk-upload-tag`, `data-max-entries`); none is from this PR.

## Findings

All open, for the author or for the merge.

### NITPICK — the search table sets its own column priorities

`catalogues_live.ex` writes `data-col-priority` 3, 2, 4, 1 for SKU, Catalogue,
Category and Status. Every other fitted table takes them from
`column_priority/1` (AGENTS.md, "Column fitting"), which gives 2, 3, 3, 1. The
order is a deliberate choice in the PR and a fair one: a hit can come from any
catalogue, so where it lives matters more than its SKU. It needs a comment
saying so, or the next tidy-up will undo it.

### NITPICK — the new fitted table is not in the row-alignment test

`list_chrome_test.exs` says every fitted table is checked. Add:

```elixir
test "every row lines up with the header: the item search results", %{conn: conn} do
  {:ok, view, _html} = live(conn, "#{@base}?q=door")
  assert_rows_line_up(render_async(view), ["item-search-results-table-fit"])
end
```

### NITPICK — "Load more" is left in the module's gettext files

Nothing in `lib/` uses the msgid any more. "Drag to reorder" is still used, by
the dependencies panel. The files are maintained by hand, so it goes only when
someone removes it from `default.pot` and every locale.

## To merge

1. Core publishes a release with #1163 and #1164.
2. Raise the floor in `mix.exs`, `test/core_pin_conformance_test.exs` and
   `AGENTS.md`; `mix deps.update phoenix_kit`.
3. `PKC_UPDATE_SNAPSHOT=1 mix test test/web/extension_slot_test.exs`, after
   reading the diff.
4. `mix precommit` and `mix test` with no `_PATH` variable set.

It merges cleanly together with #167.

## Gate

Run on this PR and #167 merged together onto `869fb79d`, with core from its
`main`: 2 doctests, 4696 tests, 1 failure (the snapshot above).
`mix compile --warnings-as-errors` is clean. `mix precommit` was not run on the
PR itself. Not checked: the pages in a browser, so dragging, the auto-load and
Esc on the price history are verified by reading the hooks, not by using them.

## After core 3.15.0

Merged at head `a96e5adb`. The two component commits are the ones reviewed above,
unchanged. New since then: #167 folded in (its review covers it; the conflict in
`api/common.ex` keeps both sides) and a dependency update. Core's own changes to
these components and to `ModuleChain` after `bac482e70` were read; none changes
what is used here.

All findings are closed, on main after the merge:

- the search table says why it orders its columns itself;
- it is in the row-alignment test;
- "Load more" is out of `default.pot` and every locale. `README.md` still named
  the removed `.AutoLoad` hook; it now names `.ColumnToggle`, which was missing.

What 3.15.0 changed for main itself, without this PR:

- the item form snapshot: core's upload markup only. Regenerated, together with
  the new hidden fields of the #165 follow-up;
- core writes a file size that rounds to 1000 in the next unit (999,999 bytes is
  "1.0 MB"). The test that pinned the old text follows;
- `bcrypt_elixir` 4 is allowed and in the lock, so `comeonin` left it.

One test in `live_surfaces_test.exs` slept a fixed 900 ms and failed on a busy
machine; it waits for the redirect now.

Gate, core 3.15.0 from Hex, no `_PATH` variable: full suite 2 doctests, 4716
tests, 0 failures. A last change to `item_form_recovery.ex` came after that run;
every item form test file was run again on it (0 failures), and `mix precommit`
is clean on the final tree. Still not opened in a browser.
