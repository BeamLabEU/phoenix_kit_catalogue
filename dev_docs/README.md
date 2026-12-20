# dev_docs

Notes for people and agents working on this repository: reviews, plans,
handoffs, audits. Nothing here is published. The Hex package and HexDocs are
built from the `files:` list in `mix.exs` (`lib`, `priv`, the root `guides/`,
`README.md`, `CHANGELOG.md`, `LICENSE`); a document a host application needs
goes into `guides/` at the repository root.

The layout is core's (`phoenix_kit`'s `dev_docs/README.md`), so a review or a
plan is in the same place in every PhoenixKit repository.

## Where a document goes

| Folder | What | Name |
|--------|------|------|
| `pull_requests/` | One folder per pull request, and nothing else. The only folder with a year level. | `{year}/{pr_number}-{slug}/{AGENT}_REVIEW.md` |
| `release_reviews/` | A review of everything since the last release, made before the next one. | `{version}/{AGENT}_REVIEW.md` |
| `reviews/` | Every other review: direct commits, a batch of merges, a topic, a week, a quality sweep. | `{YYYY-MM-DD}-{topic}/{AGENT}_REVIEW.md` |
| `handoffs/` | A note written for whoever picks the work up next: a session handoff, a working log, a deferred follow-up, a bug report or spec sent by a host application or a module. | `{YYYY-MM-DD}-{topic}.md` |
| `plans/` | The design of a change, written before or during it: a design spec, a build plan, a decision record. | `{YYYY-MM-DD}-{topic}.md` |
| `investigations/` | The diagnosis of one bug or failure mode. | `{YYYY-MM-DD}-{topic}.md` |
| `audits/` | A pattern checked across the whole module at one date, and its evidence. | `{YYYY-MM-DD}-{topic}-audit.md` |
| `guides/` | How a part of the module works, for contributors. `AGENTS.md` links to them. | `{YYYY-MM-DD}-{topic}.md` |

Only `README.md` (and a `todos.md`, if one is started) is kept directly in
`dev_docs/`. Everything else goes into a folder; a note that fits no folder
is a handoff. A folder is made when its first document is written.

## Reviews

- **Each agent writes its own file** (`CLAUDE_REVIEW.md`, `CODEX_REVIEW.md`,
  `GEMINI_REVIEW.md`, …) and never edits another agent's, except to fix a
  link to a moved document. Agents reviewing the same thing share the folder.
  A synthesis of several agents is `AGGREGATED_REVIEW.md`.
- **A pull request's folder** also holds `FOLLOW_UP.md`, how each finding
  was resolved, and may hold a `README.md` summary
  (`pull_requests/TEMPLATE.md`).
- **A release review** is filed under the version it is for:
  `release_reviews/0.53.0/`. When the same agent reviews the same release a
  second time, the later file carries the date:
  `CLAUDE_REVIEW_2026-12-21.md`.
- **A review with no release and no single PR** is filed by the day of the
  review: `reviews/2026-09-13-quality-sweep/`.
- **A review of several PRs at once** writes one file per PR under
  `pull_requests/`, and its summary under `reviews/`.
- Severities: `BUG - CRITICAL/HIGH/MEDIUM`, `IMPROVEMENT - HIGH/MEDIUM`,
  `NITPICK`.

## Moving a document

`git mv` it, then `git grep` the old path and fix every link: plans,
handoffs, other reviews, `CHANGELOG.md`, `mix.exs`, and comments in `lib/`
and `test/`.

## Earlier names

Documents written before 2026-12-20 sat directly in `dev_docs/` or in
`adr/`, `design/` and `baselines/`, and were moved here then
(`git log --follow` finds their history):

- `WEEK_REVIEW_*.md` → `release_reviews/{version}/CLAUDE_REVIEW.md` (each
  was written before the release named).
- `QUALITY_SWEEP_*.md`, `2026-07-17-code-review.md` → `reviews/`.
- `design/*.md`, `adr/0001-*.md`, the design and plan specs dated in their name
  → `plans/`; the popup quorum review → `reviews/`.
- `sweep_2026_04_*.md`, `baselines/2026-04-26/` → `audits/2026-04-26-*`.
- `followup_*.md`, the L029 working log → `handoffs/`.
- `guides/*.md` took the date they were first written.
- `phase1.md` in five PR folders → `PINCER_REVIEW.md` (#73, which names
  its reviewer) or `PHASE1_REVIEW.md` (#61, #62, #63, #66, whose reviewer
  is not named).
