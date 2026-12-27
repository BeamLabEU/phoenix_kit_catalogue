# Design decisions, 2026-12-26 (PR #163)

Open questions from the PR's general review, settled with the external panel
(codex, agy, grok, vibe, kimi; one brief for four repos, each seat in its own
copy). Decided on the arguments, not the vote; the smallest change that
settles each, the safer one when close. All six built; nothing escalated.

## C1. Duplicate detection in category-column imports — built (a)

Column mode compared every row against "no category", so a re-import was never
flagged (and an uncategorized item of the same name could match falsely). Each
row's category cell now goes through the executor's own lookup
(`Executor.category_lookup/3`, the cross-language option included), in the
preview count and in "skip duplicates" alike, so the two cannot drift. A blank
cell is uncategorized; a name no category has yet cannot be a duplicate. All
seats agreed.

## C2. Export download as a GET with every uuid — built (a)

A POST route beside the GET (both route sets), and the export page submits a
native form with the CSRF token; the GET stays for existing links. All seats
agreed; the other options (All/folder selector, a server-side token, a cap)
change more or refuse what the GET merely failed at.

## C3. PDF library showed only the newest 100 — built (a)+(b)

Filename search runs in the query for the list and the count; rows are ordered
with a uuid tiebreaker so paging neither skips nor repeats; core's load-more
footer says "Showing N of M" and loads on scroll. All seats agreed.

## C4. Import phase 1 aborted on one bad name — built (a)

Names are checked before they are written: the category changeset is validated
first, and a read-only `CrmLink.precheck_company/1` refuses a name two CRM
companies share. Any remaining phase-1 `{:error, _}` ends the import with
"nothing was imported" instead of a crash. agy argued for dropping the outer
transaction (b), since an inner `repo().rollback` always aborts the outer one;
that reopens the orphan rows the transaction exists to prevent, so the known
causes are caught before the transaction and the rare rest (a CRM role grant
failing, a concurrent unique conflict, an unexpected core error) roll the
phase back with a clear message. kimi asked for per-name isolation on the CRM
path; the precheck covers the ambiguous-name case it named.

## C5. PDF permanent delete raced an upload of the same bytes — built (a)

Upload and permanent delete take one transaction-level advisory lock keyed on
the file uuid. Upload stores the bytes outside the lock (no disk or S3 I/O
under it), then re-reads the file under the lock, revives it if it was trashed
meanwhile, and writes the extraction row and the library entry; delete counts
and hands off to the trash under the same lock. `:serializable` and its dead
`serialization_failure` clause are gone. Keyed on the uuid as agy proposed
(delete has it; core returns the same file for the same bytes); kimi's point
that both sides must use one key holds.

## C6. Translations page capped at 5 000 rows per type — built (a)

Counts, search and bulk actions read every row (`per_page: :all`); only the
table stops at 5 000, with a notice saying how many rows it leaves out. All
seats agreed.

## Escalated to Max

Nothing from this repo.
