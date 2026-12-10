# PR #162 — Fix drop zones not lighting up while files are dragged over them

Reviewer: Claude (Opus 5.5) · Author: @timujinne · Reviewed: 2026-12-10
State at review: **open**, head `e74c4527`, base `18f9002b`, mergeable into
main (`b750af8f`). No CI ran on the branch.

## Verdict

Correct and safe to merge as is. No changes to the PR's code were needed.

## What was checked

- **The trigger is real.** LiveView 1.2.16 (`phoenix_live_view.esm.js`) does
  the following:
  - It adds `phx-drop-target-active` to the closest `phx-drop-target` on a
    `dragenter` that carries files.
  - It counts drag depth, so moving over child elements does not flicker.
  - It removes the class on the last `dragleave` and on `drop`, through
    `this.js()`, so the class survives patches while it is set.
  - The class predates core's LiveView floor (`~> 1.1.34 or >= 1.2.14`).
- **No handler stops the drop first.** Neither zone sits under a hook or
  listener that stops the drop. Both are plain `phx-drop-target` +
  `allow_upload`, so LiveView sees every `dragenter`, `dragleave` and `drop`.
  This matters: core's photo-editor hook had to dispatch an empty drop for
  this reason (core 49225bd10).
- **Same look as core.** The classes are those of core's upload manager,
  file upload, media picker and media selector (core 838a4ab4a, 2026-12-07):
  `[&.phx-drop-target-active]:border-primary` and
  `[&.phx-drop-target-active]:bg-primary/10`. Core 3.11.0 on Hex does not
  ship that change yet. These are plain Tailwind arbitrary variants compiled
  by the host from this module's own sources (`css_sources/0`), so nothing
  depends on the core version.
- **The lint test** (`test/web/drop_zone_highlight_test.exs`):
  - `tag_around/2` takes the span from the last `<` before the attribute to
    the first `>` after it. That span always lies inside the real opening
    tag. A `<` or `>` inside a HEEx expression can only shorten it, which
    gives a false failure, never a false pass.
  - A `phx-drop-target=` before the file's first `<` would crash with a
    `MatchError`. That is loud too.
  - Docs, HEEx comments and `#` lines are stripped first, so prose that
    names the attribute does not count.
- **The run, with the PR's files over main:**
  - the lint test, `import_live_test`, `csp_inline_tags_test` and
    `ui_conventions_test` pass;
  - `extension_slot_test`'s item-form snapshot fails, and fails on main
    without the PR too (next finding).

## Findings

### BUG - MEDIUM (pre-existing on main, not this PR) — the item-form snapshot broke with core 3.11.0

`b750af8f Lib upgrades` moved core to 3.11.0. Core's media selector modal
now renders a "More options" row menu ("Enter a media ID…") next to its
buttons. The test "no extension registered … renders exactly as before"
compares the whole form to `test/fixtures/item_form_no_ext.html`, so it has
failed on main since that commit. The PR's branch predates the upgrade, so
it never saw this.

**Fixed on main** in the commit that adds this review: the one changed
snippet was spliced into the fixture from the actual render. It is line 310
of the fixture; the PR changes line 406. The two merge without a conflict.

### IMPROVEMENT - MEDIUM — the PDF library's drop zone is core's, and stays unlit until core releases 838a4ab4a

`PdfLibraryLive` renders core's `<.file_upload>`. That component carries the
highlight only from core 838a4ab4a on, and the release is not out yet. The
lint cannot see the zone, because the `phx-drop-target` lives in core's
markup. Nothing to do here: the zone lights up with the next core release,
with no floor raise needed, since it is a cosmetic change.

### NITPICK — hover and drag-active set the same properties

On the import zone, `hover:bg-primary/5` and the active `bg-primary/10` can
both match. Whichever comes later in the compiled CSS wins. Browsers do not
update `:hover` during a drag from outside the page, so in practice the
active style shows. Core's zones have the same pair. Left as is.

## Recommendation

Merge #162. **Done 2026-12-10:** merged into main at head `e74c4527`, with
`mix test` (4,549 tests, 0 failures) and `mix precommit` passing on the merge.

The follow-up it mentions (using core's upload manager for these
zones) is a separate decision. It would also bring core's drop handling, not
just its look.
