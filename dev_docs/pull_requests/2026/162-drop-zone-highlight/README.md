# Drop zones light up under a drag

[PR #162](https://github.com/BeamLabEU/phoenix_kit_catalogue/pull/162) styles
LiveView's `phx-drop-target-active` class on the module's two drop zones:
- the attached-files zone shared by the item, catalogue and category forms
  (`Web.Components`);
- the import wizard's file zone (`ImportLive`).

They use the classes core's own zones took in core commit 838a4ab4a. A lint
test requires the styling on every `phx-drop-target` in `lib/`.

See the [Claude review](CLAUDE_REVIEW.md), [Codex review](CODEX_REVIEW.md) and [follow-up fixes](FOLLOW_UP.md).
