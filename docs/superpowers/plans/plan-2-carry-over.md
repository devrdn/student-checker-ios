# Carry-over into Plan 2 (Google Sheets adapter and Sign-In)

These come from the reviews of Plan 1 (the core, merged at e1ad40c) and of the sheet-modules refactor (`2026-12-08-sheet-modules-batched-writes.md`). Plan 2 must turn every item below into a task or a step, or record a ruling that drops it.

## Core changes to make first (Plan 2, Task 1)
- **Guard against several Subjects sharing one spreadsheet.** Today, connecting a second Subject "as existing" to a spreadsheet the app created for another Subject takes over that Subject's unprefixed sheets. Take the unprefixed sheets only when two things hold:
  - no other Subject on this phone already uses the pair (spreadsheetID, no prefix);
  - the spreadsheet's title equals the Subject name.

  Test: Subject B connects "as existing" to the spreadsheet created for A and gets prefixed sheets.
- **Recovery path for an operation that can't be built.** An unbuildable operation at the front of the outbox (for example a Journal row whose Student or Work is gone) blocks the Subject for good. Pull only runs when the outbox is empty, so the pull that would fix it never happens.
- **Spec wording.** The gateway sketch in `docs/specs/0001-defense-recording.md` still lists "read a cell". Update it to the current protocol: `createSpreadsheet`, `url`, `sheetTitles`, `addSheet`, `readRows`, `readContents`, `readColumn`, `batchUpdate`.

## The Google adapter must match the fake (contract checklist, each item with an adapter test)
- **Sheet ID cache.** `batchUpdate` requests address sheets by numeric `sheetId`, but `SheetChange` names sheets by title. Keep a cache from title to sheetId per spreadsheet, filled from `sheetTitles`, `addSheet` and connect. Drop it on "sheet not found".
  - Test: count HTTP requests for the three reference scenarios: the first pull of 500 Students (at most 4 reads and 2 batches), one Defense (at most 2 reads and 1 batch), and 30 offline Defenses (at most 3 batches).
- **`.move` uses array semantics, the final position.** Sheets `moveDimension.destinationIndex` counts positions before the source is removed, so convert with `to > from ? to + 1 : to`. Today the core only moves upward; test a downward move as well.
- **Insert at the grid edge.** `insertDimension` with `startIndex == rowCount` or `startIndex == columnCount` (a new row or column at the very end, after the teacher deleted the spare grid) may be rejected; use `appendDimension` then. Test rows and columns.
- **Formatting inherited on insert.** Choose `inheritFromBefore`, and decide whether refilled Summary cells should also get a white background, so a teacher's colour does not spread into rows or columns the app inserts (spec story 53).
- **Text values.** Write `.text` as `userEnteredValue.stringValue` through `updateCells`, never with `USER_ENTERED`. Otherwise "21-1", "1/3" or an ID turns into a date or number.
- **Reading formulas.** `readContents` uses `valueRenderOption=FORMULA`. Check that `isAppLabTotalFormula` matches the formula text the real API returns, which may be normalised.
- **Formula references after column changes.** Sheets rewrites a formula's references when columns are inserted, deleted or moved. The core therefore rewrites app Lab Total formulas whenever a layout includes column steps; this happens in `SummarySheet.layOutChanges`, in the `mayBeStale` rule. The fake does not rewrite references, so that rule is unobservable today. Either teach the fake minimal reference rewriting, or cover it with an adapter test.
- **Grid bounds in the fake.** Give `FakeSheet` grid bounds so that a write beyond the grid fails, as it does in real Sheets. The tests then guard the rule "insert before write".
- **Batched reads.** Read Students, Works and Questions with one `values:batchGet`, and do the same for push's ID columns, possibly together with the Summary using `valueRenderOption=FORMULA`. This narrows the window in which a teacher's sort or insert between the read and the batch shifts row indices, and it saves 2–3 reads per sync.
- **Decoding off the main actor.** Make the adapter `nonisolated` and decode large responses off the main actor. A Summary is about 17k cells, and a Journal ID column about 15k.
- **Quoting sheet titles.** Prefixed sheet titles need quoting in A1 ranges.
- **Errors.** Map expired sign-in, rate limiting (429), permission denied, and retryable versus permanent failures into `GatewayError`. Backoff starts at 5 s, doubles, and is capped at 5 min, in the foreground only.
- **Ephemeral URL session**, as the spec's *Device footprint* section requires.

## Smaller follow-ups (any plan)
- `isAppLabTotalFormula` accepts any `=IFERROR(AVERAGE(…),"")`, so a teacher's tweaked formula counts as the app's and is overwritten. Spec line 138 calls such a cell an override.
- Lab Total over an explicit list of cells, so the teacher's numeric columns between Labs are not counted.
- The Summary layout recomputes `appRows` and `appColumns` at every step, and refill filters every Defense for each cell. Cache both, since this runs on the main actor (Plan 3 responsiveness).
- Add a test for a failed layout batch on the pull side.
- Compare Summary row and column IDs as UUIDs everywhere (done in this refactor; listed only as a check for the adapter's decoding).

## Plan 3 (UI), from the Plan 1 review
- The facade should return before the push.
- Version the working-copy schema, using `decodeIfPresent`, and never save over a file the app could not decode.
- Flush the working copy when the app goes to the background.
- Run housekeeping at launch.
- Keep the store's path out of tmp and Caches.
- Show `summaryLayoutDamaged`, a sheet the teacher renamed, and an operation that is permanently blocked.
- Disable "connect" while a connection is in progress.
- Hide a blank Group.
- `recordDefense` throws `.unknownSubject` if the Subject was removed while its push was running.
