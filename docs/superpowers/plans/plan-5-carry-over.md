# Carry-over into Plan 5

Items Plan 4 (engine and adapter hardening) did not finish and moved here.

## Lab Total: shape check and explicit Lab cells

**Waiting for the M6 results (Task 13 stopped at its gate).** `docs/manual-checks/google-sheets.md` has no `- **M6 results.**` line yet, so Steps 7-10 are not built. The intended change stays as written below, including that `labTotalFormula`'s argument changes from `ClosedRange<Int>?` to `[Int]` on purpose (the Lab columns in sheet order, so a teacher's column between Labs is not averaged). Run the M6 check, then redo Task 13.

Plan 4 Task 3 shipped the Summary caching only. Its Steps 6-10 (the Lab Total change) waited for a person to run a hand check on a real spreadsheet, and nobody supplied the results, so they were skipped.

Task 3 named the new SummaryModel caches `idsByRow` / `keysByColumn`; the existing `rowIDs` / `columnKeys` stayed. The Plan 5 work uses those names.

The problem: `SummaryLayout.isAppLabTotalFormula` accepts any `=IFERROR(AVERAGE(...),"")`, so a teacher's tweaked formula is overwritten (spec line 138 calls it an override), and the formula's range also counts the teacher's own numeric columns between Labs.

### Step 6 (a person, gate): record how Sheets rewrites a cell-list formula

In a scratch Google spreadsheet, type `=IFERROR(AVERAGE(D3,F3),"")` in H3; then insert a column at E, delete the column holding the original F3, move the column holding D3 two places right, and type a range formula `=IFERROR(AVERAGE(D4:F4),"")` and insert a column inside it. After each step write the exact formula text Sheets shows into a new "M6 results" block under M6 in `docs/manual-checks/google-sheets.md`. (M6 there says the formula text is the evidence for this item, used by Plan 5.) Without these results, do not do the steps below.

### Steps 7-10, the intent

- `SummaryLayout.labTotalFormula(row: Int, labColumns: [Int]) -> String`: `=IFERROR(AVERAGE(D3,E3,G3),"")` over exactly the Lab columns in sheet order; no Labs gives `=IFERROR(AVERAGE(""),"")` (unchanged).
- `SummaryLayout.isAppLabTotalFormula(_:) -> Bool`: true only for `=IFERROR(AVERAGE(<args>),"")` where `<args>` is `""`, one same-row range `X<n>:Y<n>` (the old shape, so existing sheets are rewritten to the new one), or a comma list of same-row single cells (`$` allowed) and `#REF!`; anything else is the teacher's. Adjust spacing or quoting to what the Step 6 results show Sheets writes.
- Use both in `SummaryModel.labTotalFormula`; the Lab columns are worked out once after the column steps and passed to every formula of the run.
- Tests in `SummaryLayoutTests` (`labTotal(_:)` takes the argument list; existing expectations such as `labTotal("D3:E3")` become cell lists, e.g. `labTotal("D3,E3")`):
  - `tweakedLabTotalFormulaStays`: the teacher sets the Lab Total to `=IFERROR(AVERAGE(D3,E3)*2,"")` and to `=IFERROR(AVERAGE(D3:E3,Z3),"")` (two rows); after adding a Lab both are unchanged.
  - `teachersColumnBetweenLabsIsNotAveraged`: the teacher inserts a column between Lab 1 and Lab 2 and types a number in it; after a sync the formula lists only the two Lab cells.
  - `oldRangeFormulaIsRewrittenAsCells`: the teacher sets the Lab Total back to `=IFERROR(AVERAGE(D3:E3),"")`; after a sync it is `=IFERROR(AVERAGE(D3,E3),"")`.
  - `formulaWithARefIsTheAppsAndIsRewritten`: `=IFERROR(AVERAGE(D3,#REF!),"")` is replaced by the current Lab cells.
- Commit message used by the plan: "Build the Lab Total over the Lab cells only and leave a tweaked formula alone".

Cost if the check is skipped: the narrowed check could reject the formulas Sheets rewrites, and the app would stop maintaining every Lab Total.

## From the Plan 4 reviews

Each item below ends with where Plan 5 handled it.

- **Sync.** A `CancellationError` from one Subject while the task is not cancelled (e.g. a stray `URLError.cancelled`) ends the whole pass and drops the outcome; throw only when `Task.isCancelled`, otherwise record it as `.temporarilyUnavailable` (`MobileApp/Core/Session/TeacherSession.swift`, `syncEverySubject`). A cancelled caller's queued token work still runs (`MobileApp/Google/GoogleAccount.swift`). N concurrent 401s do N serialized forced refreshes (`GoogleAccount.swift`). **Done in Plan 5 (Task 6); the two `GoogleAccount` parts have no unit test and are in the manual checks, "Three Subjects with an old token".**
- **Sync tests.** No test fails if `|| retriesAfterWait` is removed (`MobileApp/Core/Session/TeacherSession+AutoSync.swift`) (push fails for an already-synced Subject while the pass ends clean); `isCancellation`'s `Task.isCancelled` branch (same file) is untested; `MobileAppTests/BackgroundPushTests.swift`'s private `until` duplicates `SyncRetryTests.swift`'s; `MobileAppTests/BackgroundPushesTests.swift`'s `for … where` loop runs 10,000 times. **Done in Plan 5 (Task 6).**
- **Fake fidelity** (with the M6 hand check, `docs/manual-checks/google-sheets.md`). In `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift`: the inverted-range fix swaps both axes; Sheets' move rule (remove + insert) may differ at range edges; duplicate sheet titles are compared case-sensitively (Sheets: case-insensitive); a range losing one column stays `C3:C3`; the regex can match half a range before "("; missing tests for `$` ranges, an inner delete, and a range under a row move. **Done in Plan 5 (Task 7); whether Sheets echoes a new sheet title's own casing on a duplicate-title rejection is unverified and is in the M6 / Decision 12 experiments of the manual checks.**
- **Summary.** `sheetStep` rebuilds `appColumns`/`appRows` per step; `cellChanges` filters every Defense per refresh (`MobileApp/Core/Sync/SummarySheet.swift`); the performance test's setup is ~19 s per run and its 300 ms limit is close to the old time. **Done in Plan 5 (Task 2).**
- **Adapter.** Transport-thrown `CancellationError` and the "map forgotten during the batch" branch are untested; a pre-batch read that coincidentally equals the batch's result keeps a stale grid; the 11-field reset mask misses future `CellFormat` fields; the `SheetsRequests` helpers could be private; misaligned continuation at `MobileApp/Google/SheetsRequests.swift` ~:98; `batchRejectedOnceIsResentWithFreshSheetIDs` (`MobileAppTests/GoogleSheetsGatewayTests.swift`) doesn't check the resent copyPaste/repeatCell sheet IDs. **Done in Plan 5 (Task 8).**
- **Screens.** The Add Student error announcement (`MobileApp/UI/Lists/AddStudentSheet.swift`) is practically unreachable; the blank-name guards in `MobileApp/UI/Lists/AddWorkSheet.swift` and `MobileApp/UI/Subjects/AddSubjectSheet.swift` are untested. **Done in Plan 5 (Task 12): Add Student refuses a blank Group (`emptyGroup`), which makes the announcement reachable, and the blank-name guards are tested.**
- **Editor** (`MobileApp/UI/Defense/`). A question matched to the bank ignoring case is saved as `.prepared` and takes the bank's text (bends Decision 8; match exactly for `.prepared`) **Done in Plan 5 (Task 11)**; two records matching one Prepared Question both get the same ID **Done in Plan 5 (Task 11)**; the pair-ended editor's Student search loses Group/Subgroup ordering **Gone with the pair (Task 9)**; `testPairEndingKeepsTheOpenEditor` (`MobileAppUITests/`) uses a fixed 12 s delay, never types into the draft and doesn't check the pop after close **Gone with the pair (Task 9)**; `previousDefenses` scans all Subjects (`MobileApp/Core/Session/TeacherSession+Defenses.swift`) **Done in Plan 5 (Task 1)**; `GradePicker`'s 14 pt padding constant **Done in Plan 5 (Task 11)**; the `defenseOfARemovedStudent…` test checks the single `.deleteJournal` only indirectly **Done in Plan 5 (Task 9)**.
- **Docs.** The Lab Total note above should say `labTotalFormula`'s `ClosedRange<Int>?` becomes `[Int]` on purpose; `docs/superpowers/plans/plan-4-carry-over.md`'s Task 6 note: a row inserted at index 0 inherits nothing. **Done in Plan 5 (Task 14).**
