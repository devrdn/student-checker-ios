# Engine and Adapter Hardening Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close every item of `docs/superpowers/plans/plan-4-carry-over.md`, the two sync-error findings parked at the end of Plan 3, and the three Plan 3 audit findings: a sync loop that waits and stops correctly, sync errors that stay true, a Summary layout that does not redo work on the main actor, a versioned working copy, a Google adapter whose errors all map, a faithful fake, a calmer sign-in, and the screen and editor minors.

**Architecture:**
- **Core first, at the existing seam.** Sync-loop, sync-error, Summary and working-copy changes are driven through `TeacherSession` + `InMemorySubjectSpreadsheet` (`TestWorld`), as in Plans 1–3.
- **Adapter at the stub-transport seam.** Error mapping, the file split, one-way request JSON and the text format are tested through `GoogleSheetsGateway` + `StubTransport`.
- **Screens stay single-path.** The one new look difference (the editor's Close button) goes into `MobileApp/UI/Style/Glass.swift`.
- **Order.** Engine (Tasks 1–4), adapter (5–7), screens (8–9), docs (10). The fake is fixed (Task 2) before the Summary work (Task 3) so the Lab Total tests run on the fixed reference rewriting. In the adapter, the behaviour fixes (Task 5) come before the file split (Task 6): the split is then a move of reviewed code plus the JSON and format changes, and Task 5's diff stays readable in one file.

**Tech Stack:** Swift 6, SwiftUI (iOS 18 API surface plus iOS 26 glass APIs behind availability checks), Swift Testing, XCTest UI tests, GoogleSignIn-iOS 10.1 (already in the project).

**Spec:** `docs/superpowers/plans/plan-4-carry-over.md` (the work list), binding behaviour from `docs/specs/0001-defense-recording.md` and the screens/sync-status design `docs/superpowers/specs/2026-12-08-plan-3-screens-design.md`; vocabulary in `GLOSSARY.md`. How the engine and adapter were built: `docs/superpowers/plans/2026-12-07-defense-recording-core.md`, `2026-12-08-sheet-modules-batched-writes.md`, `2026-12-08-google-sheets-adapter-and-sign-in.md`, `2026-12-08-teacher-screens.md`.

## Decisions I made

1. **Cancellation is handled twice, on purpose.** The adapter maps `URLError.cancelled` to `CancellationError`, and the core never stores a sync error when the error is a `CancellationError` or the task is cancelled (the token closure can fail with other errors on cancellation). Cost if wrong: none visible; a cancelled sync simply leaves the previous error in place.
2. **A sync error is kept only while the Subject is still connected to the spreadsheet the sync started on.** This one rule covers Disconnect, Remove and reconnecting elsewhere mid-sync, for both `syncError(subjectID:)` and `lastSyncError`. Cost if wrong: a real failure that ends just after a reconnect is not shown until the next sync.
3. **Google's answers that cannot be decoded:** a body that is valid JSON but not the shape the adapter expects is `.rejected` (not retried); a body that is not JSON at all (a captive portal) stays `.temporarilyUnavailable`. A create answer without `spreadsheetId` is `.rejected` (retrying could create a second spreadsheet). Cost if wrong: a Google shape change shows "Google Sheets refused a change" instead of retrying; the teacher can still sync by hand.
4. **Text format reaches the rows that matter.** Created sheets format the Group and Subgroup columns as plain text (`TEXT`); rows the app inserts or appends keep the number format of the row before them (the insert's format reset no longer clears `numberFormat`, and an appended row first copies the format of the row before). Without the second half only the header row would be text. Cost if wrong: a teacher's own number format (say, percent) in a column also spreads to rows the app adds; colours still do not. Manual check M3 is extended to confirm rows the teacher adds in Sheets.
5. **The Lab Total change waits for evidence.** Task 3's Lab Total steps run only after a person has run the hand check in Task 3 Step 6 on a real spreadsheet and recorded the formula texts. Without them, Task 3 ships the caching only and Task 10 moves the Lab Total item to Plan 5. Cost if wrong: the narrowed check could reject the formulas Sheets rewrites, and the app would stop maintaining every Lab Total.
6. **AppAuth and GTMAppAuth stay transitive dependencies.** Adding them directly means editing `project.pbxproj`, which this project never does by hand, and Google Sign-In pins compatible versions. Instead, a Debug build traps (`assertionFailure`) when the forced-refresh path falls back because `fetcherAuthorizer` is no longer an `AuthSession`, and the manual checks gain a step for every Google Sign-In update. Cost if wrong: a Release build after an unchecked update refreshes nothing on a 401 and signs the teacher out once.
7. **Adding a Student who is already in the Group returns that Student** (same name ignoring case, same Group and Subgroup) and queues nothing, as Import already skips such names. Cost if wrong: two namesakes in one Subgroup can only be added in the spreadsheet.
8. **Questions of a saved Defense keep their text and never rejoin the bank.** A new `QuestionSource.asked(String)` records a question by its text without adding a Prepared Question; the editor opens a saved Defense with questions matched to the Work's Prepared Questions (by text, ignoring case) as `.prepared(id)` and the rest as `.asked(text)`; a Prepared Question a pull removed while the editor was open is saved as `.asked(text)` too. Spec line "a question typed during a Defense is always added" still holds for `.typed`.
9. **A Defense whose Student a pull removed** shows in the pair list as "Removed Student", cannot be opened, and can be deleted; deleting it queues only its Journal row's removal (the Student's other Defenses are not renumbered, since their rows cannot be written without the Student). This unblocks the outbox.
10. **A pull that ends the pair keeps the editor open.** The draft stays on screen with "This pair has ended because its Work is no longer in the spreadsheet." and cannot be saved; the Pair screen pops only after the editor closes.
11. **`GoogleAccount.isBusy` means an interactive sign-in is running**, nothing else; launch restores and per-request restores no longer show progress.
12. **A working copy saved by a newer app version is refused** with a readable startup message, never overwritten (the app already refuses to save over an unreadable file).

## Already fixed

None. Every carry-over item and both parked findings were rechecked against main (`80f968e`) while writing this plan, and the Plan 3 audit confirmed the same: all are still open.

## Not in this plan

- **Toolchain warning in test output** (`appintentsmetadataprocessor`): printed by Xcode's toolchain, not by the project; nothing in the repo can change it. Task 10 keeps the "recheck after Xcode updates" note in the carry-over file as "Not the project's".

## Global Constraints

- **Platform:** `IPHONEOS_DEPLOYMENT_TARGET` stays `18.0`; build with Xcode 27.2 / iOS 27 SDK. Swift 6, app target default isolation `MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`. Test suites are `@MainActor`.
- **Glass only through `MobileApp/UI/Style/Glass.swift`.** No other file contains `#available(iOS 26`, `glassEffect`, `GlassEffectContainer`, `.glass` or `.glassProminent`. No iOS 27-only API anywhere.
- **Glass rules** (design doc, *Anti-goals*): glass only on controls floating over content; never on rows, cards, lists or search results; no glass on glass; text on glass is `.primary`; at most one prominent (tinted) control per screen; system bars, toolbars and sheets get no custom background.
- **Linter:** every task that adds or changes SwiftUI files ends with
  `python3 "/Users/itusm02/Library/Application Support/Claude/local-agent-mode-sessions/67a13683-30fb-478d-b43a-8b9d90a4cac4/f101c8c2-625a-4df8-8342-768eedfc9700/rpm/plugin_01MggAL7vfswa18xtfQuFxia/skills/liquid-glass/scripts/check_glass.py" MobileApp --target 18.0`
  reporting `0 error(s), 0 warning(s)`.
- **Seams:** screens call only `TeacherSession` and `GoogleAccount` (via `AppModel`). Core tests drive only `TeacherSession` + `InMemorySubjectSpreadsheet` (`TestWorld`); adapter tests drive only `GoogleSheetsGateway` + `StubTransport`. No unit test touches `GoogleAccount`, the network or a rendered view (static pure helpers of views, such as `StudentsView.sections`, may be tested).
- **Facade changes return before the push** (Plan 3 ruling 1): no change to `commitAndPush` may make a caller wait for the network.
- **`SyncGate` is not re-entrant:** never call `push`, `syncSubject`, `refreshSubject` or `syncNow` from inside work the gate already runs; it deadlocks.
- **Existing tests stay green.** Their only allowed edits are the ones a task names.
- **English UI.** Every user-facing string is a SwiftUI literal or `LocalizedStringResource`. A task that adds or changes one ends by running `xcodebuild -exportLocalizations -project MobileApp.xcodeproj -localizationPath build/Localizations -exportLanguage en` and checking `MobileApp/Localizable.xcstrings` holds the new keys, none stale.
- **Accessibility:** every icon-only button has an accessibility label; touch targets at least 44 pt; Dynamic Type and dark mode work (system colours and text styles only, no fixed font sizes).
- **Main thread never waits on the network** (spec *Responsiveness*): no screen awaits a push or a sync before it updates or dismisses.
- **Project file:** synchronized folders; create files on disk. `project.pbxproj` is not edited.
- **Secrets:** the Google Client ID lives only in the git-ignored `Config/Google.local.xcconfig`; it never appears in a tracked file, a test or a doc.
- **Commits:** messages have no `Co-Authored-By` or other Claude attribution lines.
- **Test commands** (from the worktree root):
  - Unit: `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests -quiet`
  - One suite / test: `-only-testing:MobileAppTests/<Suite>` / `-only-testing:MobileAppTests/<Suite>/<test>()` (the `()` is required).
  - UI: same command with `-only-testing:MobileAppUITests`.
  - Build only: `xcodebuild build -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -quiet`
- **Screens are checked by eye**: each screen task ends with a screenshot of the changed screen on the iPhone 17 simulator (iOS 27) with `-UITestFakeGateway`, saved to the SDD workspace and named in the report.

## Review Focus

1. **The teacher lets go of pull-to-refresh early, or signs out mid-sync.** No "Google Sheets is busy…" banner appears and nothing pending is lost. Covered by Task 1 `cancelledRefreshLeavesNoSyncError` and `stopSyncingMidSyncLeavesNoSyncError`.
2. **The teacher disconnects or removes a Subject while it syncs.** No error comes back on the Subject (or in `lastSyncError`). Covered by Task 1 `refreshEndingAfterDisconnectLeavesNoSyncError` and `removingASubjectDuringItsPushLeavesNoSyncError`.
3. **An app update opens the file the old version saved.** Every Subject, Defense and pending change is still there. Covered by Task 4 `fileSavedBeforeVersioningOpens`.
4. **The teacher types "21-1" into the Group of a row the app added.** It stays text. Covered by Task 6 `appendedRowCopiesTheFormatOfTheRowBefore` and `insertKeepsTheNumberFormat`, and manual check M3 (Task 10).
5. **The teacher tweaks a Lab Total formula, or keeps a numeric column between Labs.** The tweak stays (an override, spec), and the teacher's column does not count in the average. Covered by Task 3 `tweakedLabTotalFormulaStays` and `teachersColumnBetweenLabsIsNotAveraged` (gated, Decision 5).

---

### Task 1: Sync loop that waits and stops correctly, and sync errors that stay true (model: opus)

Carry-over: *A retryable failure during a sync skips the wait*; *`syncsAgain` can sync once in the background*; *Removing a Subject while its push runs leaves `lastSyncError = unknownSubject`*; *Stopping the loop mid-sync leaves a misleading "busy" banner* (with the inaccurate `stopSyncing()` comment); *`stopSyncing()` in the middle of a sync is untested*; *The `BackgroundPushes` test machinery is module-internal*; *A rare out-of-order outcome can be applied in the `waitForPushes()` tests*; *Core tests for errors that are not retried*. Parked: *cancelled pull-to-refresh shows "busy"*; *a refresh in flight during Disconnect re-sets the error*.

**Files:**
- Modify: `MobileApp/Core/Session/TeacherSession+AutoSync.swift`, `MobileApp/Core/Session/TeacherSession.swift`, `MobileApp/Core/Sync/Push.swift`, `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (`connect` only)
- Test: `MobileAppTests/SyncRetryTests.swift`, `MobileAppTests/BackgroundPushTests.swift`, `MobileAppTests/BackgroundPushesTests.swift` (new)

**Interfaces:**
- `SyncLoop` gains `var retriesAfterWait = false`: a push failed with a retryable error while the loop was syncing; the loop waits before its next sync. Reset at the start of each sync, like `syncsAgain`.
- `startRetrying()`: while the loop syncs, sets `retriesAfterWait` (not `syncsAgain`).
- `runSyncLoop`: after a sync, `waits = (retryable failure || retriesAfterWait) && isInForeground`; `syncsAgain` cancels the wait only while `isInForeground`; otherwise the loop returns when `!waits`.
- `func setSyncError(_ error: (any Error)?, subjectID: UUID, syncedConnection: SpreadsheetConnection? = nil)` — a non-nil error is kept only while the Subject is on the phone and its connection equals `syncedConnection`; nil clears as today.
- `refreshSubject(_:)` captures the Subject's connection before syncing; on `CancellationError` or `Task.isCancelled` it rethrows without touching the error.
- `syncEverySubject()` stops at a cancellation and leaves it out of the failures; it also leaves out the failure of a Subject no longer on the phone. `syncNow()` throws `CancellationError` when cancelled without touching `lastSyncError`.
- `stopSyncing()` doc comment: "Cancels the sync loop, syncing or waiting, and forgets its bookkeeping; a later request starts a new loop. A sync it cancels stops at its next request and leaves each Subject's `syncError` and `lastSyncError` as they were."
- `struct PushOutcome { let subjectID: UUID; let connection: SpreadsheetConnection?; let failure: (any Error)? }`
- `final class BackgroundPushes` (in `Push.swift`, state private): `func started()`, `func ended(_ outcome: PushOutcome) -> [PushOutcome]` (outcomes to apply now, in order; `[]` while a caller waits or earlier outcomes still wait to be applied), `func waitForAll() async -> [PushOutcome]`, `var waiterCount: Int`. `TeacherSession.backgroundPushes` becomes `let`.
- `commitAndPush` records the Subject's connection after the commit in its outcome; `applyPushOutcome` applies nothing (no `lastSyncError`, no error, no retry) when the Subject is gone or connected elsewhere.
- `waitForPushes()` is compiled only `#if DEBUG`.
- Fake: `connect(_:)` calls `try Task.checkCancellation()` after its `Task.yield()`, as a request of a cancelled task fails.

- [ ] **Step 1: Write the failing tests.** In `SyncRetryTests` (use the existing `Setup`, `settle`, `until`):
  - `failedPushDuringASyncWaitsBeforeRetrying`: Subjects A (online) and B (`requestErrors[b] = .offline`); `requestSync()`; `until` A's first read happened; record on B (its push queues behind the sync). After `settle`: `sleeper.requested == seconds(5)` and A's reads since the request equal one sync's reads (measured by a sync before).
  - `requestDuringASyncDoesNotSyncAgainInTheBackground`: `requestSync()`; `until` a read happened; `requestSync()`; `appWentToBackground()`; settle: reads equal one sync's, `!isSyncLoopRunning`, `sleeper.requested.isEmpty`.
  - `failedSaveInTheBackgroundStartsNoRetry`: `appWentToBackground()`; offline; `record()`; settle: `sleeper.requested.isEmpty`, `!isSyncLoopRunning`, `pending`.
  - `pushRefusedByTheCoreStartsNoRetry`: `teacherDeleteRow(at: 1, sheet: summary)`; `record()`; settle: `lastSyncError as? TeacherSessionError == .summaryLayoutDamaged`, `sleeper.requested.isEmpty`, `pending`.
  - `stopSyncingMidSyncLeavesNoSyncError`: `requestSync()`; `until` a read happened; `stopSyncing()`; 100 yields: `syncError(subjectID:) == nil`, `lastSyncError == nil`, `!isSyncLoopRunning`, no read after the stop; `requestSync()` then settle syncs again.
  In `BackgroundPushTests`:
  - `cancelledRefreshLeavesNoSyncError`: `let task = Task { try await session.refreshSubject(id) }`; `until` a read happened; `task.cancel()`; `await task.result` is a `CancellationError`; `syncError(subjectID:) == nil`.
  - `refreshEndingAfterDisconnectLeavesNoSyncError`: start a refresh task; `until` its first read; `disconnect(subjectID:)` and `requestErrors[spreadsheet] = .permissionDenied` in the same turn; await the task: `syncError(subjectID:) == nil`.
  - `removingASubjectDuringItsPushLeavesNoSyncError`: as `recordedDefenseSurvivesItsSubjectBeingRemovedDuringThePush`, then after `waitForPushes()`: `lastSyncError == nil`, `!isSyncLoopRunning`.
  In new `BackgroundPushesTests`:
  - `outcomeEndingAfterAWaiterWasResumedWaitsForThatWaiter`: `started()` twice; `let waiter = Task { await pushes.waitForAll() }`; yield until `waiterCount == 1`; `ended(A) == []`, `ended(B) == []`; `started()`; `ended(C) == []`; `await waiter.value` lists A, B, C in that order (compare `subjectID`s).
- [ ] **Step 2: Run** suites `SyncRetryTests`, `BackgroundPushTests`, `BackgroundPushesTests`. Expected: the new tests FAIL (an extra sync, a stored error, a missing type).
- [ ] **Step 3: Implement** the interfaces above. `syncEverySubject` checks `Task.isCancelled` before each Subject.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass with no edits to existing tests.
- [ ] **Step 5: Commit** — "Wait after a push that fails during a sync, ignore cancelled syncs, and keep sync errors only for the spreadsheet they came from"

### Task 2: A fake spreadsheet that refuses what Sheets refuses (model: sonnet)

Carry-over: *The fake's reference rewriting differs from Sheets in corner cases*; *Test the fake's move rewriting directly*; *The fake allows deleting every row*; *The fake traps on a duplicate sheet title*.

**Files:**
- Modify: `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (`FormulaReference`, `FakeSheet.delete`, `addSheetsNow`)
- Test: `MobileAppTests/InMemorySpreadsheetTests.swift`

**Interfaces:**
- `FormulaReference` matches a reference or a range (`C3`, `C3:E3`) as one unit; a unit preceded by `!` (another sheet's reference, both ends) is left alone.
- Deleting a column or row inside a range shrinks it as Sheets does: a deleted start or end moves inward; a range whose every column (row) is deleted becomes `#REF!`. A single reference to the deleted column (row) becomes `#REF!` as today.
- Moving: each end follows its column (row); an inverted result is put back in order (`E3:D3` → `D3:E3`). A comment next to the code says Sheets' exact treatment of a moved range end is not verified.
- `FakeSheet.delete` throws `GatewayError.rejected("You can't delete all the rows on the sheet.")` when `rowCount == 1` (columns: `"You can't delete all the columns on the sheet."`).
- `addSheetsNow` throws `GatewayError.rejected("A sheet with the name \"<title>\" already exists. Please enter another name.")` instead of the `precondition`, before anything is added (also for a title repeated within the call).

- [ ] **Step 1: Write the failing tests** (through `batchUpdate`, `createSpreadsheet`, `addSheets` and the teacher helpers):
  - `deletingTheLastColumnOfARangeShrinksIt`: `=SUM(C3:E3)`, delete column E → `=SUM(C3:D3)`.
  - `deletingTheFirstColumnOfARangeShrinksIt`: delete column C → `=SUM(C3:D3)`.
  - `deletingTheOnlyColumnOfARangeGivesRef`: `=SUM(C3:C3)`, delete C → `=SUM(#REF!)`.
  - `referencesToAnotherSheetAreLeftAlone`: `=SUM(Other!A1:B2)+B2`, insert column at A → `=SUM(Other!A1:B2)+C2`.
  - `movingAColumnMovesItsReferences`: `=D3+F3`, move column D to index 6 → `=G3+E3`.
  - `movedRangeStaysInOrder`: `=SUM(D3:E3)`, move column E to index 2 → `=SUM(C3:E3)` (the ends land on E and C and are put back in order).
  - `deletingEveryRowIsRejected` / `deletingEveryColumnIsRejected`: a 1-row (1-column) sheet; the batch throws the `.rejected` message above and nothing changes.
  - `addingASheetWhoseTitleExistsIsRejected`: `addSheets` with an existing title, and `createSpreadsheet` with two equal titles, throw `.rejected(…)`; sheet titles unchanged; no write batch counted.
- [ ] **Step 2: Run** suite `InMemorySpreadsheetTests`. Expected: the new tests FAIL (or trap on the duplicate title).
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass.
- [ ] **Step 5: Commit** — "Make the fake shrink ranges, leave other sheets' references alone, and refuse what Sheets refuses"

### Task 3: Summary layout without repeated work, and the Lab Total over explicit Lab cells (model: opus)

Carry-over: *Cache the Summary layout work*; *Lab Total shape check and explicit Lab cells* (gated, Decision 5); *Pull's Summary sees a proposed state*.

**Files:**
- Modify: `MobileApp/Core/Sync/SummarySheet.swift`, `MobileApp/Core/Domain/SummaryLayout.swift`, `MobileApp/Core/Sync/Pull.swift` (comment only), `docs/manual-checks/google-sheets.md` (M6 results, Step 6)
- Test: `MobileAppTests/PerformanceTests.swift`, `MobileAppTests/SummaryLayoutTests.swift`

**Interfaces:**
- `SummaryModel` keeps `rowIDs: [UUID?]` (one per row) and `columnKeys: [SummaryColumnKey?]` (one per column), parsed once at `init(rows:)` and updated in `apply(_:)` (insert → nil, delete → remove, move → move, a write that touches row 0 or column 0 re-parses only that cell). `appRows`, `appColumns`, `rowID(_:)`, `columnKey(_:)` read them; nothing re-parses the sheet per query.
- `layOutChanges()` builds one `[StudentWork: [Defense]]` index (`struct StudentWork: Hashable { studentID, workID }`) from its state snapshot; `refill` reads it instead of filtering every Defense. The Lab columns are worked out once after the column steps and passed to every formula of the run.
- `Pull.swift`: a comment above `SummarySheet(… ) { proposed }` saying the closure deliberately gives the state before it is committed (checked against Push's `summarySheet(subjectID:connection:)`), so the layout matches the lists about to be committed.
- Gated (Steps 6–10): `SummaryLayout.labTotalFormula(row: Int, labColumns: [Int]) -> String` — `=IFERROR(AVERAGE(D3,E3,G3),"")` over exactly the Lab columns in sheet order; no Labs → `=IFERROR(AVERAGE(""),"")` (unchanged). `SummaryLayout.isAppLabTotalFormula(_:) -> Bool` — true only for `=IFERROR(AVERAGE(<args>),"")` where `<args>` is `""`, one same-row range `X<n>:Y<n>` (the old shape, so existing sheets are rewritten to the new one), or a comma list of same-row single cells (`$` allowed) and `#REF!`; anything else is the teacher's. Adjust spacing or quoting to what the Step 6 results show Sheets writes.

- [ ] **Step 1: Write the performance test** `addingALabToTheReferenceSubjectUnder300ms` in `PerformanceTests` (median of five; each run `addWork(name: "Extra \(n)", kind: .lab)` then `waitForPushes()`; expects the new column in the fake's Summary row 2). Run it on the unchanged code and write the time in the report. If it already passes, lower the limit to half the measured time.
- [ ] **Step 2: Run it.** Expected: FAIL against the limit.
- [ ] **Step 3: Implement** the caching and the Pull comment.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass, the new test under its limit; report before and after times.
- [ ] **Step 5: Commit** — "Keep the Summary's row and column keys and a Defense index instead of recomputing them at every step"
- [ ] **Step 6 (a person, gate): record how Sheets rewrites a cell-list formula.** In a scratch Google spreadsheet, type `=IFERROR(AVERAGE(D3,F3),"")` in H3; then insert a column at E, delete the column holding the original F3, move the column holding D3 two places right, and type a range formula `=IFERROR(AVERAGE(D4:F4),"")` and insert a column inside it. After each step write the exact formula text Sheets shows into a new "M6 results" block under M6 in `docs/manual-checks/google-sheets.md`. The executor asks the person for these; **if they are not available, skip Steps 7–10, report "Lab Total waiting for M6", and Task 10 moves the item to Plan 5.**
- [ ] **Step 7: Write the failing tests** in `SummaryLayoutTests` (update `labTotal(_:)` to take the argument list; the existing expectations `labTotal("D3:E3")` etc. become the cell lists, e.g. `labTotal("D3,E3")` — the only allowed edits to existing tests here):
  - `tweakedLabTotalFormulaStays`: teacher sets the Lab Total to `=IFERROR(AVERAGE(D3,E3)*2,"")` and to `=IFERROR(AVERAGE(D3:E3,Z3),"")` (two rows); after adding a Lab both are unchanged.
  - `teachersColumnBetweenLabsIsNotAveraged`: teacher inserts a column between Lab 1 and Lab 2 and types a number in it; after a sync the formula lists only the two Lab cells.
  - `oldRangeFormulaIsRewrittenAsCells`: teacher sets the Lab Total back to `=IFERROR(AVERAGE(D3:E3),"")`; after a sync it is `=IFERROR(AVERAGE(D3,E3),"")`.
  - `formulaWithARefIsTheAppsAndIsRewritten`: `=IFERROR(AVERAGE(D3,#REF!),"")` is replaced by the current Lab cells.
- [ ] **Step 8: Run** suite `SummaryLayoutTests`. Expected: the new tests FAIL.
- [ ] **Step 9: Implement** the two gated functions and use them in `SummaryModel.labTotalFormula`.
- [ ] **Step 10: Run the whole unit suite; commit** — "Build the Lab Total over the Lab cells only and leave a tweaked formula alone"

### Task 4: A versioned working copy (model: sonnet)

Carry-over: *Version the working-copy schema*.

**Files:**
- Modify: `MobileApp/Core/WorkingCopy/WorkingCopy.swift`, `MobileApp/Core/WorkingCopy/WorkingCopyStore.swift`, `MobileApp/App/AppModel.swift` (startup message only)
- Test: `MobileAppTests/WorkingCopyFileTests.swift` (new)

**Interfaces:**
- `WorkingCopy.currentVersion = 1`; `var version = WorkingCopy.currentVersion`, encoded as `"version"`.
- `WorkingCopy.init(from:)` and `SubjectState.init(from:)` decode every field that has a default with `decodeIfPresent` (a missing `version` reads as 1). A comment in `WorkingCopy.swift` states the rule: new fields are optional or decoded with `decodeIfPresent`; `currentVersion` goes up only for a change an older app cannot read.
- `enum WorkingCopyError: LocalizedError { case savedByNewerVersion(Int) }` thrown by `FileWorkingCopyStore.load()` when `version > currentVersion`; `errorDescription` "This data was saved by a newer version of the app. Update the app to open it." `AppModel` shows it as `startupError` (it already shows `localizedDescription`).

- [ ] **Step 1: Write the failing tests** (a JSON literal written to a temporary file, opened through `TeacherSession(gateway:store: FileWorkingCopyStore(url:))`):
  - `fileSavedBeforeVersioningOpens`: a file in today's shape without `version` and without `lastHousekeeping` and one Subject without `outbox`: `subjects` has the Subject, `pendingChangeCount == 0`.
  - `savedFileCarriesItsVersion`: after a change and `flush()`, the file's JSON has `"version": 1`.
  - `fileFromANewerVersionIsRefused`: `"version": 2` → the session init throws `WorkingCopyError.savedByNewerVersion(2)` and the file is unchanged.
- [ ] **Step 2: Run** suite `WorkingCopyFileTests`. Expected: FAIL.
- [ ] **Step 3: Implement**; export localizations (Global Constraints).
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass (including `PerformanceTests.workingCopyUnder2MB`).
- [ ] **Step 5: Commit** — "Version the working copy and read files saved before fields were added"

### Task 5: Every adapter failure maps to a gateway error, and grid counts stay current (model: opus)

Carry-over: *An undecodable answer is retried forever*; *Non-URLError transport errors are unmapped*; *A non-finite number escapes as `EncodingError`*; *Grid counts come from before the POST*; *Adapter tests for the ruled branches*. Parked: the adapter half of *`URLError.cancelled` maps to `.temporarilyUnavailable`*.

**Files:**
- Modify: `MobileApp/Google/GoogleSheetsGateway.swift`, `MobileApp/Google/HTTPTransport.swift` (doc comment)
- Test: `MobileAppTests/GoogleSheetsGatewayTests.swift`, `MobileAppTests/Support/StubTransport.swift`

**Interfaces:**
- `HTTPTransport.send` doc: throws `URLError` when no answer came, or `CancellationError`.
- `send(_:forceRefresh:)`: `URLError.cancelled` and `CancellationError` → `CancellationError`; other `URLError` → `gatewayError(_:)` as today; any other error → `.temporarilyUnavailable`.
- `post(_:to:)`: an `EncodingError` → `GatewayError.rejected("A number in the change is not finite.")`.
- `decoded(_:)`: valid JSON of the wrong shape → `.rejected("Google's answer could not be read.")`; not JSON → `.temporarilyUnavailable`.
- `createSpreadsheet`: no `spreadsheetId` → `.rejected("Google's answer has no spreadsheet ID.")`.
- `SheetGrid: Equatable`. After a batch, each touched sheet's grid is stored only if the map still holds the grid the batch was built from; otherwise the map's newer counts stay.
- `StubTransport`: `enqueue(_ error: any Error)`; `enqueue(status:json:heldBy:)` with `final class ReplyLatch: Sendable { func release() }`, whose reply waits until released.

- [ ] **Step 1: Write the failing tests:**
  - `cancelledRequestThrowsCancellation`: `URLError(.cancelled)` → `CancellationError`.
  - `otherTransportErrorsMapToTemporarilyUnavailable`: `CocoaError(.fileReadUnknown)` → `.temporarilyUnavailable`.
  - `nonFiniteNumberIsRejectedAndNothingIsSent`: `writeCell(.number(.nan), …)` → `.rejected("A number in the change is not finite.")`; only the warm-up request was sent.
  - `answerThatIsNotJSONIsTemporarilyUnavailable` (`"<html>…"`), `answerOfTheWrongShapeIsRejected` (`{"sheets":"x"}` → `.rejected("Google's answer could not be read.")`).
  - `otherClientErrorIsRejectedWithGooglesMessage`: 409 with a message → `.rejected(message)`.
  - `emptySheetListsSendNoRequest`: `readRows(sheets: [])` and `readColumn(0, sheets: [])` return `[]`, no request.
  - `infoWithoutATitleGivesAnEmptyTitle`.
  - `createAndAddSheetsRefusedWith400AreRejected`: both → `.rejected(message)`.
  - `createAnswerWithoutSpreadsheetIDIsRejected`.
  - `hiddenIndexesOutsideTheGridAreNotSent`: `addSheets` with `hiddenRows: [5]`, `hiddenColumns: [9]` on a 1 × 2 sheet sends no `updateDimensionProperties`; `createSpreadsheet` sends metadata for the grid's rows and columns only.
  - `gridCountsAReadStoredDuringTheBatchAreKept`: warm `Students` at 3 rows; start `batchUpdate([.insert(.rows, at: 3, …)])` with its reply held; while held, `readRows(sheets: ["Students"])` answers `rowCount: 10`; release; the next `.insert(.rows, at: 10, …)` is an `appendDimension`.
- [ ] **Step 2: Run** suite `GoogleSheetsGatewayTests`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass.
- [ ] **Step 5: Commit** — "Map cancelled, unknown and unreadable adapter failures, refuse non-finite numbers, and keep grid counts a read stored meanwhile"

### Task 6: Request builders in their own file, one-way request JSON, Group and Subgroup as text (model: sonnet)

Carry-over: *`GoogleSheetsGateway.swift` is about 500 lines*; *Make the request JSON one-way*; *Created sheets keep Group and Subgroup as text*; *`newSheet(prefix:)` builds a dummy connection*.

**Files:**
- Create: `MobileApp/Google/SheetsRequests.swift`
- Modify: `MobileApp/Google/GoogleSheetsGateway.swift`, `MobileApp/Google/SheetsJSON.swift`, `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift` (`NewSheet`), `MobileApp/Core/Gateway/SheetLayout.swift`, `MobileApp/Core/Domain/Models.swift`, `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (text columns kept)
- Test: `MobileAppTests/GoogleSheetsGatewayTests.swift`, `MobileAppTests/ConnectingSubjectTests.swift`

**Interfaces:**
- `nonisolated enum SheetsRequests` (in `SheetsRequests.swift`) holds every request builder moved from the gateway: `static func batch(_ changes: [SheetChange], titles: [String], grids: [String: GoogleSheetsGateway.SheetGrid]) throws -> (requests: [SheetsJSON.Request], grids: [(title: String, grid: GoogleSheetsGateway.SheetGrid)])`, `sheetWithGrid(_:)`, `properties(of:sheetId:)`, `gridSize(of:)`, `rowData(_:)`, `value(of:)` and their helpers. Step 1 is a pure move: no test changes.
- `SheetsJSON`: read types `ReadRowData { values: [ReadCellData]? }` and `ReadCellData { formattedValue; userEnteredValue }` (Decodable, used by `GridData`); write types `RowData`, `CellData { userEnteredValue; note; userEnteredFormat }`, `CellFormat { backgroundColor; backgroundColorStyle; numberFormat }`, `ColorStyle`, `Color`, `NumberFormat { type: String }` are `Encodable` only. `ExtendedValue`, `SpreadsheetProperties`, `GridProperties` stay `Codable`.
- `NewSheet.textColumns: Set<Int> = []`. `SheetKind.textColumns`: Students `[2, 3]`, Journal `[4, 5]`, Summary `[2]`, others `[]`.
- `SpreadsheetConnection.title(of kind: SheetKind, prefix: String?) -> String` (static) used by the instance `title(of:)` and by `SheetKind.newSheet(prefix:)`, which no longer builds a connection.
- Adapter (Decision 4): `createSpreadsheet` gives every starting-grid cell of a text column `userEnteredFormat.numberFormat {type: "TEXT"}`; `addSheets` adds one `repeatCell` per text column over the whole column (`fields: "userEnteredFormat.numberFormat"`) in its batch. An inserted row or column's format reset uses the field mask of every `userEnteredFormat` field except `numberFormat`; an appended row or column at index > 0 is first given the format of the one before with `copyPaste` (`pasteType: "PASTE_FORMAT"`), then reset the same way.
- Fake: keeps each sheet's text columns (shifted with column inserts, deletes and moves, like hidden columns); teacher helper `isTextColumn(_:sheet:in:) -> Bool`.

- [ ] **Step 1: Move the builders** to `SheetsRequests.swift`; run the whole unit suite. Expected: all pass unchanged. Commit — "Move the Sheets request builders out of the gateway".
- [ ] **Step 2: Write the failing tests:**
  - `createSpreadsheetFormatsGroupAndSubgroupAsText`: the create body's Students cells in columns C and D carry `numberFormat.type == "TEXT"`, column B does not.
  - `addSheetsFormatsGroupAndSubgroupAsText`: the batch holds a `repeatCell` with `range {sheetId, startColumnIndex: 2, endColumnIndex: 3}` and `fields: "userEnteredFormat.numberFormat"` per text column.
  - `insertKeepsTheNumberFormat`: the reset `repeatCell`'s `fields` lists the `userEnteredFormat` subfields without `numberFormat` (update `insertInsideTheGridInheritsFromBeforeAndResetsFormat`, `insertAtRowZeroDoesNotInheritFromBefore` and `gridCountsFollowDeletesAndCarryToTheNextBatch` to the new mask — the only allowed edits).
  - `appendedRowCopiesTheFormatOfTheRowBefore`: an insert at the grid edge sends `appendDimension`, `copyPaste` from row index − 1 with `PASTE_FORMAT`, then the hide reset and the format reset (update `insertAtTheGridEdgeAppends`).
  - `ConnectingSubjectTests.createdSheetsKeepGroupAndSubgroupAsText`: after `connectToNewSpreadsheet`, the fake's Students columns 2 and 3, Journal 4 and 5, and Summary 2 are text columns.
- [ ] **Step 3: Run** suites `GoogleSheetsGatewayTests`, `ConnectingSubjectTests`. Expected: the new tests FAIL.
- [ ] **Step 4: Implement** the JSON split, `textColumns`, the title function and the format requests.
- [ ] **Step 5: Run the whole unit suite and a build.** Expected: all pass.
- [ ] **Step 6: Commit** — "Make the request JSON one-way and keep Group and Subgroup as text in created and added rows"

### Task 7: Sign-in that shows progress only for a sign-in, and a 401 that cannot sign out a newer sign-in (model: opus)

Carry-over: *`isBusy` covers restores, and flickers while signed out*; *A late `tokenWasRejected` can sign out a newer sign-in*; *The forced refresh bypasses Google Sign-In's refresh queue*; *Decide on AppAuth and GTMAppAuth as direct dependencies* (Decision 6); *The 401 resend test checks only the URL*.

**Files:**
- Modify: `MobileApp/Google/GoogleAccount.swift`, `MobileApp/Google/GoogleSheetsGateway.swift` (`tokenRejected` signature and its call), `MobileApp/App/AppModel.swift` (wiring)
- Test: `MobileAppTests/GoogleSheetsGatewayTests.swift`

**Interfaces:**
- `GoogleSheetsGateway.init(transport:accessToken:tokenRejected: @escaping @Sendable (_ token: String) async -> Void)` — called with the refreshed token Google refused.
- `GoogleAccount.tokenWasRejected(_ token: String)` — signs out only when `GIDSignIn.sharedInstance.currentUser?.accessToken.tokenString == token`.
- `GoogleAccount.isBusy` — true only while `signIn()` runs (including its wait for earlier flows); `runningFlows` goes away.
- `accessToken(forceRefresh:)` — all token work runs one call at a time through `@ObservationIgnored private var lastTokenWork: Task<String, any Error>?` (each call waits for the previous one's result first), so a forced refresh never overlaps Google Sign-In's own `refreshTokensIfNeeded`.
- `refreshedToken(of:)` — `assertionFailure("Google Sign-In no longer hands out a GTMAppAuth AuthSession; check refreshedToken(of:)")` in the fallback branch, and its doc comment records Decision 6.

- [ ] **Step 1: Write the failing adapter tests:**
  - Update `secondUnauthorizedReportsTheRejectedToken`: `RecordingSignIn` records rejected tokens; expects `["t2"]` (allowed edit; `RecordingSignIn.tokenWasRejected(_:)` takes the token).
  - `unauthorizedResendsTheSameMethodAndBody`: a `batchUpdate` answered 401 then 200 sends two POSTs to the same URL with equal `httpBody` and `Content-Type`.
- [ ] **Step 2: Run** suite `GoogleSheetsGatewayTests`. Expected: FAIL (signature, missing check). The suite's `makeGateway(accessToken:)` passes `tokenRejected: { _ in }` (allowed edit).
- [ ] **Step 3: Implement** the gateway and `GoogleAccount` changes and the `AppModel` wiring.
- [ ] **Step 4: Run the whole unit suite and a build.** Expected: all pass.
- [ ] **Step 5: Commit** — "Sign out only the sign-in whose token Sheets refused, run token refreshes one at a time, and show progress only for a sign-in"

### Task 8: Screen minors, the Students order, and the missing helper tests (model: sonnet)

Carry-over: *Inline errors in `AddSubjectSheet` and `ConnectExistingSheet` are not cleared on edit*; *`AddWorkSheet` shows an "empty name" error*; *The Add Student and Import result and error footers are not announced*; *`PairSetupSheet`'s `ErrorBanner` has a no-op action*; *`AddStudentSheet` has no in-flight guard* (Decision 7); *No unit tests for `launchPath(pair:subjects:)`, `spreadsheetID(from:)` and `StudentsView.sections`*; *`UserMessageTests` does not assert the excluded cases*. Audit: *Students grouped by Group, then Subgroup*.

**Files:**
- Modify: `MobileApp/UI/Subjects/AddSubjectSheet.swift`, `MobileApp/UI/Subject/ConnectExistingSheet.swift`, `MobileApp/UI/Lists/AddWorkSheet.swift`, `MobileApp/UI/Lists/AddStudentSheet.swift`, `MobileApp/UI/Lists/ImportStudentsSheet.swift`, `MobileApp/UI/Lists/StudentsView.swift`, `MobileApp/UI/Pair/PairSetupSheet.swift`, `MobileApp/Core/Session/TeacherSession+Lists.swift`
- Test: `MobileAppTests/ScreenHelperTests.swift` (new), `MobileAppTests/ListEditingTests.swift`, `MobileAppTests/UserMessageTests.swift`

**Interfaces:**
- `addStudent` returns the Student already in the same Group and Subgroup with the same name (ignoring case) and queues nothing.
- `StudentsView.sections(of:groupOrder:)` — same signature; within a Group, Students ordered by Subgroup (`localizedStandardCompare`, no Subgroup last), keeping the given (surname) order inside a Subgroup; blank Group last as "No Group". The row keeps the Subgroup as its secondary line.
- `AddSubjectSheet`: `.onChange(of: name) { error = nil }`; `create()` returns at once for a blank name. `ConnectExistingSheet`: `.onChange(of: text) { error = nil }`. `AddWorkSheet.add()` returns at once for a blank name.
- `AddStudentSheet`: `@State isAdding` disables Add and makes `add()` return while a call runs. `AddStudentSheet` and `ImportStudentsSheet` post `AccessibilityNotification.Announcement` with the footer text whenever the error or the result is set.
- `PairSetupSheet`: the banner's `.openSpreadsheet` opens `session.spreadsheetURL(subjectID:)` with `openURL`.

- [ ] **Step 1: Write the failing tests:**
  - `ListEditingTests.addingAStudentTwiceAddsThemOnce`: two `addStudent` calls with "Petrov Ivan" / "petrov ivan", Group 21-1 → one Student, one Students row after `waitForPushes()`, both calls return the same ID.
  - `ScreenHelperTests.launchPathOpensTheRunningPair` (pair on a listed Subject → `[.subject(id), .pair]`), `launchPathIsEmptyWithoutAPair`, `launchPathIsEmptyWhenThePairsSubjectIsGone`.
  - `spreadsheetIDFromALink` (`https://docs.google.com/spreadsheets/d/abc123/edit#gid=0` → `abc123`), `spreadsheetIDFromABareID` (`"  abc123 "` → `abc123`), `spreadsheetIDFromBlankTextIsNil`.
  - `studentsAreGroupedByGroupThenSubgroup`: Students (surname order) A 21-1/2, B 21-1/1, C 21-1 (none), D blank Group, E 21-2/1 with groupOrder `["", "21-1", "21-2"]` → sections `21-1: [B, A, C]`, `21-2: [E]`, `"": [D]`.
  - `UserMessageTests.excludedSessionErrorsGetTheGenericMessage`: each of `noPair, invalidGrade, invalidScore, unknownQuestion, unknownDefense, unknownSubject, hasPendingChanges` → generic text, nil action.
- [ ] **Step 2: Run** suites `ListEditingTests`, `ScreenHelperTests`, `UserMessageTests`. Expected: the duplicate and the section-order tests FAIL; the rest pass at once (they pin existing behaviour).
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run the unit suite, the UI tests, a build and the linter; screenshot** Students with two Subgroups in one Group, and Add Student showing an error. Expected: all pass, linter clean.
- [ ] **Step 5: Commit** — "Clear stale form errors, guard Add Student, order Students by Subgroup, and test the screens' helpers"

### Task 9: The pair list and the Defense editor (model: sonnet)

Carry-over: *The initials circle in `DefenseRow` is a fixed 40 x 40*; *The row time uses the device time zone*; *A full swipe-delete snaps back*; *The pair list hides Defenses whose Student a pull removed* (Decision 9); *Delete has no in-flight guard*; *In edit mode all questions are `.typed`* (Decision 8); *An unsaved draft disappears when a pull ends the pair* (Decision 10); *`GradePicker` hardcodes `Color.white`*; *`subjectID` is recomputed on every body evaluation*; *`DefenseRecord.value` needs a comment on `Int(number)`*. Audit: *Close is "Cancel" below iOS 26 and a glass xmark on 26+*.

**Files:**
- Modify: `MobileApp/Core/Session/TeacherSession+Defenses.swift`, `MobileApp/UI/Pair/DefenseRow.swift`, `MobileApp/UI/Pair/PairView.swift`, `MobileApp/UI/Defense/DefenseEditor.swift`, `MobileApp/UI/Defense/DefenseDraft.swift`, `MobileApp/UI/Defense/GradePicker.swift`, `MobileApp/UI/Style/Glass.swift`
- Test: `MobileAppTests/RecordingDefenseTests.swift`, `MobileAppTests/DefenseDraftTests.swift`

**Interfaces:**
- `QuestionSource.asked(String)` — recorded by its text; never adds a Prepared Question.
- `DefenseRecord.isStudentListed: Bool`; `record(of:in:)` no longer returns nil (a removed Student gives `studentName == ""`, `isStudentListed == false`); `pairDefenses()` keeps such Defenses.
- `deleteDefense(id:)` for a Defense whose Student is gone (Work listed) queues only `[.deleteJournal(id)]`.
- `summaryText(of:)` comment: `Int(number)` is exact because the Summary number is always whole (a Grade, or `answeredSummary`'s rounded score average).
- `DefenseDraft.init(editing record: DefenseRecord, preparedQuestions: [PreparedQuestion])` — `.prepared(id)` for a text match (trimmed, ignoring case), `.asked(text)` otherwise; `inputs(knownPreparedIDs:)` saves a vanished Prepared Question as `.asked(text)`.
- `DefenseEditor`: `private let subjectID: UUID?` set in `init` (the pair's Subject for `.new`, the Subject holding the Defense for `.edit`); `@State isDeleting` guards Delete and Save; a new Defense with `session.pair == nil` shows "This pair has ended because its Work is no longer in the spreadsheet." in `messages` and Save shows it instead of saving.
- `PairView`: `.sheet(item:onDismiss:)` pops the pair route on dismiss when the pair ended while the editor was open; the `onChange` pops only when no editor is shown. Swipe Delete is `Button("Delete") {…}.tint(.red)` (no destructive role, so a full swipe no longer animates the row away). A row with `!isStudentListed` reads "Removed Student", is not tappable, and keeps swipe Delete.
- `DefenseRow(defense:timeZone:)` formats the time with `Date.FormatStyle(time: .shortened, timeZone: timeZone)` from `session.timeZone`; the circle is `@ScaledMetric(relativeTo: .subheadline) var circle: CGFloat = 40`.
- `GradePicker`: the chosen chip uses `.buttonStyle(.borderedProminent)`, the others `.bordered` (circle / capsule border shapes, same sizes), so the system picks the label colour; no `Color.white`.
- `Glass.swift`: `struct CloseButton: View { init(action: @escaping () -> Void) }` — iOS 26+: `Button(role: .close, action:)`; below: `Button("Cancel", action:)`; both `.accessibilityLabel("Cancel")`. The editor's cancellation item uses it.

- [ ] **Step 1: Write the failing tests:**
  - `RecordingDefenseTests.askedQuestionKeptOnEditDoesNotRejoinTheBank`: record with `.typed("Why?")`; remove that Prepared Question; `updateDefense` with `.asked("Why?")` → `preparedQuestions` has no "Why?", the Journal row still lists "Why?".
  - `defenseOfARemovedStudentStaysInThePairAndCanBeDeleted`: record offline for Petrov; teacher deletes Petrov's row; sync (online) — the Defense is in `pairDefenses()` with `isStudentListed == false`; `deleteDefense` → after `syncNow()`, `pendingChangeCount == 0` and the Journal has no row for it.
  - `DefenseDraftTests.editingMatchesPreparedQuestionsByText`: record questions "What is a session?" (bank has "what is a session?") and "Gone" → sources `.prepared(id)` and `.asked("Gone")`.
  - Rename `preparedQuestionGoneFromTheWorkIsSavedAsTyped` to `…IsSavedAsAsked` and expect `.asked(text)`; update `editingKeepsResults` to the new `init` (the only allowed edits).
- [ ] **Step 2: Run** suites `RecordingDefenseTests`, `DefenseDraftTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the core and draft changes; run the two suites. Expected: PASS.
- [ ] **Step 4: Implement** the screen changes; export localizations.
- [ ] **Step 5: Run the unit suite, the UI tests, a build and the linter; screenshot** the pair list with a removed-Student row, the editor in edit mode with a ticked prepared question in the bank, and the grade chips in dark mode. Expected: all pass, linter clean.
- [ ] **Step 6: Commit** — "Keep removed Students' Defenses deletable, keep an edited Defense's questions out of the bank, and keep the draft when the pair ends"

### Task 10: Manual checks and the carry-over map (model: sonnet)

**Files:**
- Modify: `docs/manual-checks/google-sheets.md`, `docs/superpowers/plans/plan-4-carry-over.md`
- Create (only if something moves): `docs/superpowers/plans/plan-5-carry-over.md`

- [ ] **Step 1: Manual checks.** In `docs/manual-checks/google-sheets.md`:
  - M3: add "Type `21-1` by hand into the Group of a row the app added, and of a row you added in Sheets: both stay text."
  - M6: point to the "M6 results" block (Task 3) and change "deferred to Plan 3" to "used by Plan 4".
  - S5: replace "The Pair screen and the Subject's row show a banner" with "The Pair and Subject screens show a banner".
  - *Also check*: "Pull to refresh on the Subject screen and let go at once, and sign out during a sync: no 'Google Sheets is busy' banner appears"; "Sign in again while a sync that gets a 401 is running: you stay signed in"; "At launch the account menu shows the person icon, not progress, while the sign-in is restored"; "After updating Google Sign-In, run the 401 unit tests and a Debug build once: `refreshedToken(of:)` must not trap".
- [ ] **Step 2: Carry-over map.** In `plan-4-carry-over.md` mark each item "Done in Plan 4 (Task N)", the toolchain warning "Not the project's; recheck after Xcode updates", and add the two parked findings and the three audit findings with their task. If Task 3 skipped Steps 7–10, mark the Lab Total item "Moved to Plan 5" and create `plan-5-carry-over.md` holding it with the Step 6 instructions; otherwise create no file.
- [ ] **Step 3: Run the whole unit suite, the UI tests and the linter.** Expected: all pass, linter clean.
- [ ] **Step 4: Commit** — "Record the Plan 4 manual checks and where every carry-over item went"

## Carry-over map

| Item | Task |
|---|---|
| Sync engine: retry skips the wait; `syncsAgain` in background | 1 |
| Sync engine: Summary layout cache; Pull comment | 3 |
| Sync engine: Lab Total shape check and explicit Lab cells | 3 (gated; else Plan 5) |
| Sync engine: working-copy schema version | 4 |
| Sync engine: `newSheet(prefix:)` dummy connection | 6 |
| Adapter: text format for Group and Subgroup; one-way JSON; file split | 6 |
| Adapter: undecodable answer; non-URLError; non-finite number; grid counts | 5 |
| Fake: reference rewriting; move test; delete every row; duplicate title | 2 |
| Tests: adapter ruled branches | 5 |
| Tests: core errors not retried | 1 |
| Toolchain warning | Not in this plan |
| Sign-in: `isBusy`; late `tokenWasRejected`; refresh queue; AppAuth decision; 401 resend test | 7 |
| Sync errors: removed Subject's push; stop mid-sync banner and comment; stop mid-sync test; `BackgroundPushes` internal; out-of-order outcome | 1 |
| Parked: cancelled refresh shows "busy"; refresh during Disconnect | 1 |
| Screens: inline errors; AddWork empty Return; VoiceOver footers; PairSetup no-op; AddStudent guard and duplicate | 8 |
| Screens: initials circle; row time zone; swipe snap-back; removed Students' Defenses | 9 |
| Editor: delete guard; edit-mode questions; draft lost on pair end; `GradePicker` white; `subjectID` | 9 |
| Tests: `launchPath`, `spreadsheetID`, `StudentsView.sections`; `UserMessageTests` excluded cases | 8 |
| Tests: `Int(number)` comment | 9 |
| Tests: out-of-order outcome in `waitForPushes()` | 1 |
| Audit: Students by Group then Subgroup | 8 |
| Audit: editor Close button per OS | 9 |
| Audit: S5 wording | 10 |
