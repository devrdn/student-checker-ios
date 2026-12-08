# Design notes: Summary module and ID-keyed sheet modules with batched writes

Input for the plan `2026-12-08-sheet-modules-batched-writes.md`. Comes from an architecture review of the core after Plan 1 (main @ e1ad40c). Vocabulary: module, interface, implementation, depth, seam, adapter, leverage, locality.

## Why
Plan 2 adds the real Google Sheets v4 adapter for `SubjectSpreadsheetGateway`. Today the core drives the gateway one row or cell at a time:
- **Summary reconcile.** It makes about 2 gateway calls per inserted row or column. The first pull of the reference data set (500 Students, 30 Works) issues about 1,060 sequential writes. Google's per-user write quota is about 60 per minute.
- **`refreshSummaryCell`.** It reads the whole Summary again for every cell, even when reconcile has just read it.
- **Upsert and delete.** Every upsert or delete reads the whole sheet to find one row. Deleting a Defense re-upserts every renumbered Journal row, and each one re-reads the Journal.
- **ID matching follows different rules in different places:**
  - `SummaryLayout.cell` compares the exact uppercase string.
  - `SummaryModel.appRows` parses UUIDs.
  - `rowIDs`/`columnIDs` compare raw text with `uuidString`.
  - `claimID` in Pull does not trim; `rowIndex` in Push trims and parses.
  - As a result, an ID typed in lower case, or with a stray space, makes the row be deleted and re-inserted (the teacher's Final Grade is lost), or gives the Student a new ID (`unknownStudent` afterwards).
- **Column layouts in three places.** Each sheet's columns are described in `SheetLayout` (headers), `Push.perform` (encoding a row) and `Pull` (decoding a row).

## Decisions (controller rulings; the plan must follow them)

1. **Gateway: one batched write call, applied in order and atomically.** Add to `SubjectSpreadsheetGateway` a single call that applies an ordered list of changes to one spreadsheet as one request. It mirrors Sheets `spreadsheets.batchUpdate`, which is atomic and applies requests in order.
   - The change kinds are whatever the core needs today: insert or delete rows and columns, move a row or column, write cells (value, note, white background) and write whole rows.
   - The fake applies all of the changes or none of them, and can be told to fail the next batch before or after applying it, as today's failure injection does.
   - Replace, don't layer: once nothing calls the per-call mutation methods (insert, delete, move, write cell or row, append), remove them from the protocol. The fake keeps its teacher-side helpers for tests.
   - Reads stay as they are:
     - `readContents`, which is formula-aware and needs one request per sheet;
     - a new read of one column only, used for ID lookups;
     - sheet titles.
2. **One ID rule.** One function, used everywhere, turns a cell into a `UUID?`: trim whitespace, then parse case-insensitively. The app always writes the canonical uppercase `uuidString`. Every place that compares IDs uses it, in the Summary rows and columns and in every ID-keyed sheet.
3. **Summary module (one deep module).** It owns everything about the Summary sheet:
   - the header rows and the structure check (`summaryLayoutDamaged`);
   - the hidden ID row and column, and the block rules (amended rulings I1, I2, I3 from Plan 1);
   - the Lab Total formula and the override rule;
   - Summary cell content from Defenses.

   Its interface is small:
   - bring the sheet into step with the Subject's Students and Works;
   - refresh the cells for some (Student, Work) pairs.

   Internally it reads the Summary once, plans every change against its local model, and sends one batch. Within one push it reuses its model for later `refreshSummaryCell` operations instead of re-reading.
   - An atomic batch removes the reason for "write the marker right after each insert" (ruling I1). The new code still must not leave a half-applied block when the batch fails, because the fake rejects the whole batch.
   - Teacher columns and rows inside the block are skipped and never written. New items go right after the preceding app item. The header guard is unchanged. A re-inserted Student row or Work column is refilled.
4. **ID-keyed sheet modules: Students, Works, Questions, Journal.** One module (or one generic module with a per-kind column codec) per kind:
   - It knows its columns in both directions, and its header row from `SheetLayout`.
   - It owns the header offset and the one ID rule.
   - **On pull:** read the rows, decode them into records, and assign IDs to hand-added rows. All claimed IDs go out as one batch.
   - **On push:** read the ID column once, then send all upserts and deletes for that sheet as one batch. Appends become writes at explicit row indices after the last used row, so a retry after a lost response finds the rows by ID and updates them (idempotent, as today).
5. **Push grouping.** The outbox stays as it is: operations are idempotent and keyed by ID, and an operation leaves the outbox only after success. Push may take a run of consecutive operations that touch the same sheet and send them as one batch. It removes them from the outbox only after that batch succeeds, and only if they are still at the front of the outbox (the same re-check as today). The order in which operations reach the sheet stays the outbox order.
6. **Behaviour is preserved.** All 98 existing tests stay green, with only mechanical changes (for example the names of failure-injection helpers). Tests still drive only `TeacherSession` and `InMemorySubjectSpreadsheet` (the one seam).
7. **New guard tests through the seam.** The fake counts reads and write batches. Tests assert fixed request counts, independent of the number of Students:
   - The first pull and Summary layout of the 500-Student reference data set costs a small fixed number of write batches (say at most 5).
   - Saving one Defense online costs at most 3 reads and at most 2 write batches.
   - Deleting a Defense with several renumbered attempts costs one Journal batch.
   - A lower-case or space-padded ID cell is still matched, in Students, Journal and the Summary row and column, with no row re-inserted and no new ID claimed.
8. **Not in this plan:**
   - the real Google adapter and Sign-In (Plan 2);
   - the facade returning before push, and working-copy schema versioning (Plan 3);
   - the F4 multi-Subject guard (Plan 2, Task 1);
   - the Lab Total explicit-cell formula.

   Optional, only if it falls out naturally: one value for "this Student's Defenses of this Work", which yields ordered attempts, Journal rows and the Summary cell. It replaces the four repeated filter, order and number passes.

## Files today (main @ e1ad40c)
- `MobileApp/Core/Gateway/`: `SubjectSpreadsheetGateway.swift`, `InMemorySubjectSpreadsheet.swift`, `SheetLayout.swift`
- `MobileApp/Core/Domain/`: `Models.swift`, `StudentOrdering.swift`, `DefenseRules.swift`, `SummaryLayout.swift`
- `MobileApp/Core/Sync/`: `Pull.swift`, `Push.swift`, `SyncGate.swift`, `SummaryReconcile.swift`
- `MobileApp/Core/Session/`: `TeacherSession.swift`, `TeacherSession+Lists.swift`, `TeacherSession+Defenses.swift`, `Housekeeping.swift`
- `MobileApp/Core/WorkingCopy/`: `WorkingCopy.swift`, `WorkingCopyStore.swift`
- `MobileAppTests/`: `Support/TestWorld.swift` and 11 suites
