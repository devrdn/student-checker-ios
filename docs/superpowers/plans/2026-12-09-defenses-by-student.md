# Defenses by Student Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the pair with a Group roster and a Student screen, let the teacher remove Students and Prepared Questions through visible controls, add a "Sync Automatically" switch, fix the UX review's flow problems on these screens, and close every item of `docs/superpowers/plans/plan-5-carry-over.md` (the Lab Total change only once the M6 results exist).

**Architecture:** Core changes are driven through `TeacherSession` + `InMemorySubjectSpreadsheet` (`TestWorld`), adapter items through `GoogleSheetsGateway` + `StubTransport`. The pair stays in the core until the roster replaces it (Task 9). Every new screen gets a DEBUG launch path through the fake gateway for XCUITest and screenshots. Order: core (1–5), sync/fake/adapter carry-over (6–8), screens (9–12), the gated Lab Total (13), docs (14), then the closing reviews.

**Tech Stack:** Swift 6, SwiftUI (iOS 18 API surface plus iOS 26 glass APIs behind availability checks), Swift Testing, XCTest UI tests, GoogleSignIn-iOS 10.1 (already in the project).

**Spec:** `docs/superpowers/specs/2026-12-09-defenses-by-student-design.md` (binding), amending `docs/specs/0001-defense-recording.md`; work list `docs/superpowers/plans/plan-5-carry-over.md`; vocabulary in `GLOSSARY.md`. This branch builds on `plan-4-hardening` (not merged yet).

## Decisions I made

1. **The pair leaves the core in Task 9**, with its screens, so Tasks 1–8 keep a working app.
2. **The sync switch is working-copy state** (`syncsAutomatically`, `decodeIfPresent`, default `true`): facade-testable and restored with the data; an added key needs no version bump.
3. **Off means nothing automatic**, `requestSync()` included (a sign-in from a banner does not sync by itself). `syncNow()` (Sync button) and `refreshSubject(_:)` (pull to refresh, connecting) still sync; a failed one starts no retry while off.
4. **Chips follow the Summary's column order:** Labs in Works-sheet order, then the Individual Work.
5. **Defenses on a Work removed from the spreadsheet** show on the Student screen in a last "Removed Work" section, view-only (anti-goal: nothing recorded becomes invisible).
6. **Add Student refuses a blank Group too** (`emptyGroup`, like Import), which makes its error footer and announcement reachable (carry-over *Screens*).
7. **Retryable failures (offline, Google busy) are a quiet grey line**; the orange banner is for what the teacher must fix. The Sync button has no badge.
8. **A stray `CancellationError`** (task not cancelled) is recorded as `GatewayError.temporarilyUnavailable` by syncs and pushes alike.
9. **Editing a saved Defense matches Prepared Questions by exact trimmed text**, each Prepared Question once (first matching record); the rest are `.asked(text)`.
10. **A removed Student's or removed Work's attempt opens the editor read-only** (viewed and deleted, not edited); Delete Defense only while the Work is listed.
11. **"Pending" for a Student** means an outbox operation names them: `upsertStudent(id)`, `refreshSummaryCell(studentID: id, …)`, or `upsertJournal` of one of their Defenses.
12. **Fake:** case-insensitive titles and the one-axis range swap are fixed; a range shrunk to one column (`C3:C3`) and moved range ends stay unverified (comment + manual check).
13. **The format-reset field mask stays an explicit list** in one named constant (Sheets has no "all but `numberFormat`" mask).
14. **The reference data set is built once per test process** and copied into each performance test's world.

## Global Constraints

- **Platform:** `IPHONEOS_DEPLOYMENT_TARGET` stays `18.0`; build with Xcode 27.2 / iOS 27 SDK. Swift 6, app target default isolation `MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`. Test suites are `@MainActor`.
- **Glass only through `MobileApp/UI/Style/Glass.swift`.** No other file contains `#available(iOS 26`, `glassEffect`, `GlassEffectContainer`, `.glass` or `.glassProminent`. No iOS 26/27-only API anywhere else (e.g. no `navigationSubtitle`). Chips and attempt rows are content: no glass.
- **Glass rules** (design doc, *Anti-goals*): glass only on controls floating over content; never on rows, cards, lists or search results; no glass on glass; text on glass is `.primary`; at most one prominent (tinted) control per screen; system bars, toolbars and sheets get no custom background.
- **Linter:** every task that adds or changes SwiftUI files ends with
  `python3 "/Users/itusm02/Library/Application Support/Claude/local-agent-mode-sessions/67a13683-30fb-478d-b43a-8b9d90a4cac4/f101c8c2-625a-4df8-8342-768eedfc9700/rpm/plugin_01MggAL7vfswa18xtfQuFxia/skills/liquid-glass/scripts/check_glass.py" MobileApp --target 18.0`
  reporting `0 error(s), 0 warning(s)`.
- **Seams:** screens call only `TeacherSession` and `GoogleAccount` (via `AppModel`), plus `UserDefaults` for the remembered roster Group. Core tests drive only `TeacherSession` + `InMemorySubjectSpreadsheet` (`TestWorld`) and assert only teacher-observable results; adapter tests drive only `GoogleSheetsGateway` + `StubTransport`. No unit test touches `GoogleAccount`, the network or a rendered view (static pure helpers of views may be tested, in `ScreenHelperTests`).
- **Facade changes return before the push** (Plan 3 ruling 1): no change to `commitAndPush` may make a caller wait for the network.
- **`SyncGate` is not re-entrant:** never call `push`, `syncSubject`, `refreshSubject` or `syncNow` from inside work the gate already runs; it deadlocks.
- **Existing tests stay green.** Their only allowed edits are the ones a task names.
- **Working copy:** `WorkingCopy.currentVersion` is `2` from Task 4 on; a version-1 file opens (its `pair` key ignored from Task 9 on); a higher version is refused.
- **English UI.** Every user-facing string is a SwiftUI literal or `LocalizedStringResource`. A task that adds or changes one ends by running `xcodebuild -exportLocalizations -project MobileApp.xcodeproj -localizationPath build/Localizations -exportLanguage en` and checking `MobileApp/Localizable.xcstrings` holds the new keys, none stale.
- **Accessibility:** every icon-only button has an accessibility label; touch targets at least 44 × 44 pt (`@ScaledMetric`); Dynamic Type and dark mode work (system colours and text styles only, no fixed font sizes); at accessibility sizes no mid-word hyphenation (`lineLimit` + `minimumScaleFactor`, or icon-only with a label); no horizontal scrolling inside rows.
- **Main thread never waits on the network** (spec *Responsiveness*): no screen awaits a push or a sync before it updates or dismisses.
- **Project file:** synchronized folders; create files on disk. `project.pbxproj` is not edited. In **Files** lists, `App/`, `Core/`, `Google/` and `UI/` paths are under `MobileApp/`, test files under `MobileAppTests/` (UI tests: `MobileAppUITests/`).
- **Secrets:** the Google Client ID lives only in the git-ignored `Config/Google.local.xcconfig`; it never appears in a tracked file, a test or a doc.
- **Commits:** messages have no `Co-Authored-By` or other Claude attribution lines.
- **DEBUG launch paths** exist only `#if DEBUG` and only with `-UITestFakeGateway`: `-UITestDefenses` records the seed Defenses, `-UITestOpen <screen>` opens a `UITestScreen` (mechanism in Task 9, cases added by later tasks), `-UITestOffline` and `-UITestRemovedStudent` as their tasks say.
- **Test commands** (from the worktree root):
  - Unit: `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests -quiet`
  - One suite / test: `-only-testing:MobileAppTests/<Suite>` / `-only-testing:MobileAppTests/<Suite>/<test>()` (the `()` is required).
  - UI: same command with `-only-testing:MobileAppUITests`.
  - Build only: `xcodebuild build -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -quiet`
- **Design quality** (the teacher: "главное — чтобы дизайн был грамотный"): every task that adds or changes a screen loads the Skill `swiftui-app-design:swiftui-screens` and the Skill `liquid-glass:liquid-glass` before writing UI, follows them (native navigation, lists and forms, system controls, empty/loading/error states, Dynamic Type, dark mode, iOS 18 classic look and iOS 26+ glass), and its reviewer judges the screenshots against them.
- **Screens are checked by eye**: screen tasks end with iPhone 17 (iOS 27) screenshots in `<workspace>/screens/task<N>-<screen>-<variant>.png`, named in the report: `xcrun simctl install booted build/DerivedData/Build/Products/Debug-iphonesimulator/MobileApp.app`; `xcrun simctl launch --terminate-running-process booted com.devrdn.studentchecker -UITestFakeGateway -UITestDefenses -UITestOpen <screen>`; wait 3 s; `xcrun simctl io booted screenshot <path>`. Variants: `xcrun simctl ui booted appearance dark`, `xcrun simctl ui booted content_size accessibility-extra-extra-extra-large` (reset afterwards).

## Review Focus

1. **A busy Student at the largest text size:** chips wrap, each stays tappable and on screen, nothing scrolls sideways. Task 9 `testRosterAtTheLargestTextSize`.
2. **Removing a Student whose offline Defenses have not synced:** refused with the reason, nothing queued. Task 4 `removingAStudentWithPendingChangesIsRefused`.
3. **An update opening the Plan 4 build's file** with pending changes and a running pair: everything opens, pending unchanged, the pair gone. Task 4 `version1FileOpensWithItsPendingChanges`, Task 9 `version1FileWithAPairOpens`.
4. **Sync off, Defenses recorded, app relaunched, sync on:** nothing synced while off, still off after the relaunch, one push when on. Task 5 `syncSwitchIsRememberedAfterRestart`, `turningSyncOnSyncsOnce`.
5. **The remembered Group disappears, or a Subgroup already contains the Group's name:** the roster falls back to the first Group; labels stay readable. Task 9 `rememberedGroupGoneFallsBackToTheFirst`, `groupChoiceLabels`.

---

### Task 1: Defenses on an explicit Subject and Work (model: sonnet)

Design *Session and storage*; carry-over *Editor*: `previousDefenses` scans all Subjects.

**Files:**
- Modify: `Core/Session/TeacherSession+Defenses.swift`, `UI/Defense/DefenseEditor.swift` (save), `UI/Defense/StudentPicker.swift` (`previousDefenses`), `App/UITestSeed.swift`, `App/SheetCheckView.swift`
- Test: `RecordingDefenseTests.swift`, `Support/TestWorld.swift`, `PerformanceTests.swift`, and every test that calls `recordDefense` (mechanical)

**Interfaces:**
- Produces: `func recordDefense(subjectID: UUID, workID: UUID, studentID: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord`: no pair needed; throws `unknownSubject`, then `checkStillListed`'s errors, then the existing validation errors.
- Produces: `func previousDefenses(subjectID: UUID, studentID: UUID, workID: UUID) -> [DefenseRecord]`: that Subject only.
- `startPair`, `endPair`, `pairDefenses`, `pair`, `noPair` stay for the pair screens until Task 9; nothing throws `noPair` any more. The editor passes its `subjectID`/`workID`. `TestWorld.buildReferenceDataSet()` records on `work.id` without pairs; `recordingADefenseUnder100ms` records on `s.data.works.last`.

- [ ] **Step 1: Write the failing tests** in `RecordingDefenseTests` (replacing `recordWithoutPairFails`, an allowed edit):
  - `recordingNeedsNoPair`: `endPair()`; record on `lab2`, grade 5; `waitForPushes()` → the Journal data row has `[6] == "Lab 2"`, `[7] == "1"`.
  - `recordingOnAnotherSubjectsWorkIsRefused`: a second Subject's Work ID → `.unknownWork`; both Subjects' `pendingChangeCount` unchanged.
  - `recordingForAnUnknownSubjectIsRefused`: `subjectID: UUID()` → `.unknownSubject`.
  - In `removedWorkEndsPairAndRefusesDefenses` the `noPair` expectation becomes recording on `lab1` throwing `.unknownWork` (allowed edit).
- [ ] **Step 2: Run** suite `RecordingDefenseTests`. Expected: build FAILS.
- [ ] **Step 3: Implement** both signatures; migrate every caller (pass the Subject and Work the test's pair used; drop `startPair` lines that only served `recordDefense`, keep those of tests about the pair).
- [ ] **Step 4: Run the whole unit suite, the UI tests and a build.** Expected: all pass.
- [ ] **Step 5: Commit**: "Record a Defense on the Subject and Work it names, without a pair"

### Task 2: Summary without repeated work, and a reference data set built once (model: opus)

Carry-over *Summary*; Decision 14.

**Files:**
- Modify: `Core/Sync/SummarySheet.swift`, `Core/Sync/Push.swift`, `Core/Gateway/InMemorySubjectSpreadsheet.swift`
- Test: `PerformanceTests.swift`, `Support/TestWorld.swift`

**Interfaces:**
- `SummaryModel`: `private(set) var appRows: [Int]`, `private(set) var appColumns: [Int]` stored, set in `init(rows:)`, kept current by `apply(_:)`; `sheetStep` and `cellChanges` read them.
- `SummarySheet.cellChanges(studentID: UUID, workID: UUID, in state: SubjectState, defenses: [StudentWork: [Defense]]) throws -> [SheetChange]` (still `mutating`); `pushRun` builds the index once per run (`Dictionary(grouping:)` by `StudentWork`), only when the run holds a `refreshSummaryCell`.
- `InMemorySubjectSpreadsheet.copy() -> InMemorySubjectSpreadsheet`: same spreadsheets, online, no failure flags, empty logs.
- `TestWorld.init(sheets: InMemorySubjectSpreadsheet = InMemorySubjectSpreadsheet(), store:today:sleep:)`.
- `static func TestWorld.withReferenceDataSet(store: any WorkingCopyStore = InMemoryWorkingCopyStore()) async throws -> (world: TestWorld, data: ReferenceDataSet)`: the first call runs `buildReferenceDataSet()` and caches the session's `copy`, a `copy()` of the fake and the data in a `@MainActor` static; each call returns a new world whose store got the cached copy (`save` + `flush`) before its session loads, a `copy()` of the fake set offline (as after the build), and the clock after the last Defense. Infrastructure only: no test asserts on the copy.

- [ ] **Step 1: Write the performance test** `pushingOneDefenseOfTheReferenceSubjectUnder100ms` (online after `syncNow()`; each run records one Defense on `data.works[0]` and awaits `waitForPushes()`; expects no pending changes). Run it on the unchanged code; report its median and the per-test setup time; set its limit to half the median.
- [ ] **Step 2: Run** it. Expected: FAIL against its limit.
- [ ] **Step 3: Implement** the interfaces; `PerformanceTests.setUp()` uses `withReferenceDataSet` with a `FileWorkingCopyStore` at a new temporary URL.
- [ ] **Step 4: Run** suite `PerformanceTests`. Expected: all pass; report setup time (target under 2 s after the first test) and medians. Then set `addingALabToTheReferenceSubjectUnder300ms`'s limit to twice its median, rounded up to 10 ms, at most 300 ms (allowed edit).
- [ ] **Step 5: Run the whole unit suite.** Expected: all pass.
- [ ] **Step 6: Commit**: "Keep the Summary's app rows and columns current, index Defenses once per push, and build the reference data set once"

### Task 3: The roster and a Student's Defenses (model: opus)

Design *Subject screen = Group roster* (data), *Student screen* (data), *Session and storage* (budgets); Decisions 4, 5, 11.

**Files:**
- Create: `Core/Session/TeacherSession+Roster.swift` (`StudentWork` moves here from `SummarySheet.swift`)
- Test: `RosterTests.swift` (new), `PerformanceTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated struct GroupChoice: Hashable, Codable, Sendable { let group: String; let subgroup: String? }`; `func groupChoices(subjectID: UUID) -> [GroupChoice]`: each Group of `groups(subjectID:)`, then its Subgroups.
  - `func rosterWorks(subjectID: UUID) -> [Work]`: Labs in sheet order, then the Individual Work.
  - `struct WorkMark: Identifiable, Equatable { let work: Work; let value: String?; let isGrade: Bool; let attempts: Int; var id: UUID { work.id } }`: `value` is the latest Defense's `DefenseRecord.value` (nil: none); `isGrade` when that Defense has a Grade.
  - `struct RosterRow: Identifiable, Equatable { let student: Student; let marks: [WorkMark]; let hasPendingChanges: Bool; var id: UUID { student.id } }`.
  - `func roster(subjectID: UUID, choice: GroupChoice?, query: String) -> [RosterRow]`: blank query → the choice's Students (`subgroup == nil`: all its Subgroups; nil choice: everyone) by surname; else `searchStudents` with the choice's Group/Subgroup. One pass over the Defenses builds `[StudentWork: (latest: Defense, count: Int)]` (latest as in `DefenseRules.orderedByRecording`).
  - `func pendingStudentIDs(subjectID: UUID) -> Set<UUID>` (Decision 11).
  - `struct WorkDefenses: Identifiable, Equatable { let workID: UUID; let work: Work?; let defenses: [DefenseRecord]; var id: UUID { workID } }` (`work == nil`: removed).
  - `func studentDefenses(subjectID: UUID, studentID: UUID) -> [WorkDefenses]`: one per `rosterWorks` Work (possibly empty), then one per removed Work holding Defenses of the Student; attempts oldest first.

- [ ] **Step 1: Write the failing tests** in `RosterTests` (Antonenko Ivan 21-1/21-1/1, Shevchenko Taras 21-1, Bondar Olha 21-2; Works Lab 1, Coursework (Individual), Lab 2 in that sheet order):
  - `rosterShowsEveryWorkOfTheGroupsStudents`: Shevchenko Lab 1 grade 8, then Lab 1 answered + half; choice `21-1`, query `""` → names `["Antonenko Ivan", "Shevchenko Taras"]`; Shevchenko's mark names `["Lab 1", "Lab 2", "Coursework"]`; Lab 1 `value == "1.5/2"`, `!isGrade`, `attempts == 2`; Lab 2 `value == nil`, `attempts == 0`.
  - `gradeMarkIsAGrade`: one Defense with grade 7 → `value == "7"`, `isGrade`.
  - `rosterOfASubgroupListsOnlyIt`: choice `(21-1, 21-1/1)` → `["Antonenko Ivan"]`.
  - `rosterSearchSpansTheSubjectGroupFirst`: choice `21-2`, query `"o"` → Bondar, then the 21-1 Students by surname.
  - `rosterMarksStudentsWithPendingChanges`: offline record for Shevchenko → only his row pending; online `syncNow()` → none.
  - `groupChoicesListGroupsThenTheirSubgroups` → `[(21-1, nil), (21-1, 21-1/1), (21-2, nil)]`.
  - `studentDefensesListEveryAttemptByWork`: Shevchenko Lab 2 grade 6, Lab 1 grade 8, Lab 1 grade 9 → works `[Lab 1, Lab 2, Coursework]`; Lab 1 attempts `[1, 2]`, values `["8", "9"]`; Coursework `[]`.
  - `defensesOfARemovedWorkComeLast`: record on Lab 2; teacher deletes its Works row; `syncNow()` → last entry `work == nil` with that Defense.
  - `PerformanceTests`: `rosterOfTheReferenceSubjectUnder50ms` (`roster(choice: nil, query: "")`) and `studentScreenOfTheReferenceSubjectUnder50ms` (`studentDefenses` of `data.students[0]`).
- [ ] **Step 2: Run** suites `RosterTests`, `PerformanceTests`. Expected: build FAILS.
- [ ] **Step 3: Implement** the interfaces.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass; report both medians.
- [ ] **Step 5: Commit**: "Add the roster and a Student's Defenses by Work as session read calls"

### Task 4: Remove a Student, keep removed Students' names, working copy version 2 (model: opus)

Design *Removing a Student* (both designer's calls), *Removed Students*; Review Focus 2, 3.

**Files:**
- Modify: `Core/WorkingCopy/WorkingCopy.swift`, `Core/Session/TeacherSession.swift` (error case), `TeacherSession+Lists.swift`, `TeacherSession+Defenses.swift`, `TeacherSession+Roster.swift`, `Core/Sync/Push.swift`, `Core/Sync/Pull.swift`, `UI/Common/UserMessage.swift`
- Test: `RemovingStudentTests.swift` (new), `WorkingCopyFileTests.swift`, `UserMessageTests.swift`

**Interfaces:**
- `OutboxOperation.deleteStudent(UUID)`: `sheet == .students`, `needsSummaryLayout == true`; push writes `row(.delete(id:))`, and the run's layout deletes the Summary row.
- `SubjectState.removedStudents: [Student] = []` (`decodeIfPresent`): a Student leaving the list (app or pull) is kept while the phone holds any of their Defenses; dropped with the last one, or when a pull lists the ID again.
- `WorkingCopy.currentVersion = 2`; `TeacherSessionError.studentHasPendingChanges` → `UserMessage` "Sync this Student's Defenses first."
- `func removeStudent(subjectID: UUID, studentID: UUID) async throws`: refuses `notConnected`, `unknownStudent`, `studentHasPendingChanges`; else `commitAndPush(…, [.deleteStudent(id)])`.
- `func removedStudents(subjectID: UUID) -> [Student]`: unlisted Students with Defenses on the phone, by surname; one removed before version 2 has `fullName == ""`, `group == ""`.
- A removed Student's `DefenseRecord.studentName` is the saved name (`""` if unknown); `isStudentListed` stays false.

- [ ] **Step 1: Write the failing tests** in `RemovingStudentTests` (Petrov Ivan and Shevchenko Taras, 21-1; Lab 1; Petrov has one synced Defense):
  - `removingAStudentDeletesTheirRowsAndKeepsTheJournal`: `removeStudent`; `waitForPushes()` → no Petrov row in Students or Summary; his Journal row stays; he is in neither `students(subjectID:)` nor `roster(choice: nil, query: "")`; `pendingChangeCount == 0`.
  - `removedStudentKeepsTheirName`: `removedStudents == [Petrov Ivan, 21-1]`; his `studentDefenses` record has `studentName == "Petrov Ivan"`, `!isStudentListed`.
  - `removingAStudentWithPendingChangesIsRefused`: offline record for Petrov → `.studentHasPendingChanges`; pending unchanged; still listed.
  - `removingAStudentOfADisconnectedSubjectIsRefused` → `.notConnected`.
  - `removedStudentIsForgottenWithTheirLastDefense`: remove Petrov, delete his Defense → `removedStudents` empty.
  - `removedStudentWithoutDefensesIsNotKept`: remove Shevchenko → `removedStudents` empty.
  - `studentRemovedByHandKeepsTheirName`: teacher deletes Petrov's row; `syncNow()` → `removedStudents == [Petrov Ivan]`. `studentBackInTheSpreadsheetIsListedAgain`: then a row with his ID is appended; `syncNow()` → listed, `removedStudents` empty.
  - `removalOfflineReachesTheSheetAfterARestart`: offline `removeStudent`; `restart()`; online `syncNow()` → no Petrov row in Students or Summary.
  - `WorkingCopyFileTests.version1FileOpensWithItsPendingChanges`: a `"version": 1` file whose Subject's outbox holds `upsertStudent` and `refreshSummaryCell` → `pendingChangeCount == 2`. `savedFileCarriesItsVersion` expects `2`, `fileFromANewerVersionIsRefused` uses `3` (allowed edits).
  - `UserMessageTests`: `.studentHasPendingChanges` → "Sync this Student's Defenses first.", no action.
- [ ] **Step 2: Run** suites `RemovingStudentTests`, `WorkingCopyFileTests`, `UserMessageTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces; export localizations.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass (including `workingCopyUnder2MB`).
- [ ] **Step 5: Commit**: "Remove a Student from the app, keep removed Students' names while their Defenses stay, and save the working copy as version 2"

### Task 5: The "Sync Automatically" switch (model: opus)

Design *Automatic sync switch*; Decisions 2, 3; Review Focus 4.

**Files:**
- Modify: `Core/WorkingCopy/WorkingCopy.swift`, `Core/Session/TeacherSession+AutoSync.swift`, `Core/Sync/Push.swift`, `UI/Subjects/AccountMenu.swift`, `docs/specs/0001-defense-recording.md`
- Test: `SyncSwitchTests.swift` (new)

**Interfaces:**
- `WorkingCopy.syncsAutomatically: Bool = true` (`decodeIfPresent`).
- `var syncsAutomatically: Bool { get }`; `func setSyncsAutomatically(_ isOn: Bool)`: to off → commit, `stopSyncing()`; to on → commit, `requestSync()`; unchanged → nothing.
- While off: `requestSync()`, `networkBecameAvailable()`, `startRetrying()` return at once; `appBecameActive()` only records the foreground; `commitAndPush` commits and starts no push. `syncNow()` and `refreshSubject(_:)` unchanged.
- `AccountMenu`: `Toggle("Sync Automatically", isOn:)` in every state but `.notConfigured`.
- Spec: story 41 gains "unless I turned automatic sync off"; new story after 44: "As a teacher, I want to turn automatic sync off and sync only when I tap Sync, so that the app uses the network only when I say so."; *Sync engine* and *Energy and network*: the triggers apply while automatic sync is on; with it off, only on demand.

- [ ] **Step 1: Write the failing tests** in `SyncSwitchTests` (`ManualSleeper`; one connected Subject with a Student and Lab 1; settle/until as in `SyncRetryTests`):
  - `syncIsAutomaticByDefault`.
  - `withSyncOffAChangeStaysOnThePhone`: off; record; `waitForPushes()` → pending 1, `readCount` and `writeBatchCount` unchanged, `!isSyncLoopRunning`.
  - `withSyncOffLaunchForegroundAndNetworkDoNotSync`: off; `appBecameActive()`, `networkBecameAvailable()`, `requestSync()`; 100 yields → `readCount` unchanged, `!isSyncLoopRunning`.
  - `withSyncOffSyncNowStillSyncs`: off; record; `syncNow()` → pending 0, Journal row present. `withSyncOffAFailedSyncNowStartsNoRetry`: off, offline, record, `try? await syncNow()`, settle → `sleeper.requested.isEmpty`.
  - `withSyncOffPullToRefreshPulls`: off; teacher appends a Student; `refreshSubject` → listed.
  - `turningSyncOnSyncsOnce`: off; record; on; settle → pending 0, reads since equal one sync's reads (measured before), `sleeper.requested.isEmpty`.
  - `turningSyncOffStopsAWaitingRetry`: offline record → `sleeper.isWaiting`; off → `!isSyncLoopRunning`, `cancelledWaits == 1`.
  - `syncSwitchIsRememberedAfterRestart`: off; `restart()` → `!syncsAutomatically`; a record stays pending.
- [ ] **Step 2: Run** suite `SyncSwitchTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces, the toggle and the spec edits; export localizations.
- [ ] **Step 4: Run the whole unit suite, the UI tests, a build and the linter.** Expected: all pass, linter clean. (The menu is judged in the closing UX review: `simctl` cannot open a menu.)
- [ ] **Step 5: Commit**: "Add a Sync Automatically switch that keeps changes on the phone until the teacher syncs"

### Task 6: Stray cancellations, the token queue, and the sync tests (model: opus)

Carry-over *Sync*, *Sync tests*; Decision 8.

**Files:**
- Modify: `Core/Session/TeacherSession.swift`, `TeacherSession+AutoSync.swift`, `Core/Sync/Push.swift`, `Core/Gateway/InMemorySubjectSpreadsheet.swift`, `Google/GoogleAccount.swift`
- Create: `Support/Yielding.swift`
- Test: `SyncRetryTests.swift`, `BackgroundPushTests.swift`, `BackgroundPushesTests.swift`

**Interfaces:**
- `static func syncFailure(_ error: any Error) -> (any Error)?` replaces `isCancellation(_:)`: nil when `Task.isCancelled`; `GatewayError.temporarilyUnavailable` for a `CancellationError` otherwise; else `error`. `refreshSubject` stores and throws the mapped failure (a nil one rethrows `CancellationError` untouched); `syncEverySubject` throws only when `Task.isCancelled`; the background push maps before `applyPushOutcome`.
- Fake: `var cancelsRequests: Set<SpreadsheetID> = []` (calls on those throw `CancellationError` though the task is not cancelled); `var failsCancelledRequestsWith: GatewayError?` (a cancelled task's request throws it instead of `CancellationError`).
- `GoogleAccount.accessToken(forceRefresh:)`: a caller cancelled before its queued work starts skips it (`withTaskCancellationHandler` cancels its own work, which begins with `try Task.checkCancellation()`); later calls still wait for it. A forced call while a forced refresh is queued or running shares it (`@ObservationIgnored private var forcedRefresh: Task<String, any Error>?`; no single caller cancels it). No unit test (seam rule); Task 14 adds a manual check.
- `@MainActor func yieldUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async` (up to 10,000 yields; records an issue if the condition never holds). `SyncRetryTests.until`, `BackgroundPushTests.until` and `BackgroundPushesTests`' `for … where` loop use it (allowed edits).

- [ ] **Step 1: Write the failing tests:**
  - `SyncRetryTests.strayCancellationIsATransientFailure`: Subjects A, B; `cancelsRequests = [a.spreadsheet]`; teacher appends a Student to B; `requestSync()`; settle → `syncError(A) as? GatewayError == .temporarilyUnavailable`, B lists the Student, `sleeper.requested == seconds(5)`.
  - `BackgroundPushTests.cancelledRefreshFailingWithAnotherErrorLeavesNoSyncError`: `failsCancelledRequestsWith = .offline`; refresh task; `yieldUntil` a read; cancel; result is a failure; `syncError(subjectID:) == nil`.
  - `SyncRetryTests.pushFailingForASyncedSubjectDuringACleanPassStillWaits`: Subjects A, B, C; measure one sync's reads; `requestSync()`; `yieldUntil` reads since exceed one sync's (A done, B running); `requestErrors[a] = .offline`; record on A (its push queues behind B's sync, ahead of C's); settle → `sleeper.requested == seconds(5)`, `lastSyncError == nil`, A pending.
- [ ] **Step 2: Run** suites `SyncRetryTests`, `BackgroundPushTests`. Expected: the first two FAIL, the third passes.
- [ ] **Step 3: Prove the third guards `retriesAfterWait`:** delete `|| syncLoop.retriesAfterWait` in `runSyncLoop`, run that test, see it FAIL, restore the line.
- [ ] **Step 4: Implement** the interfaces, `Yielding.swift` and the helper replacements.
- [ ] **Step 5: Run the whole unit suite and a build.** Expected: all pass.
- [ ] **Step 6: Commit**: "Treat a stray cancellation as a transient failure, skip cancelled callers' token work, share one forced refresh, and pin the retry after a clean pass"

### Task 7: A fake that rewrites ranges and titles like Sheets (model: sonnet)

Carry-over *Fake fidelity*; Decision 12.

**Files:**
- Modify: `Core/Gateway/InMemorySubjectSpreadsheet.swift` (`FormulaReference`, `duplicateTitleError`)
- Test: `InMemorySpreadsheetTests.swift`

**Interfaces:**
- An inverted range swaps only the edited axis's components (with their `$`); the other axis stays as written.
- The reference pattern's lookahead also excludes `:`, so a reference followed by `:` is never rewritten alone.
- Duplicate sheet titles compare case-insensitively; lookups by title stay exact.
- A comment above `apply(toRange:_:)` names the unverified cases (a one-column range stays `C3:C3`; moved range ends) and points to `docs/manual-checks/google-sheets.md`.

- [ ] **Step 1: Write the tests:**
  - `movedRangeEndKeepsTheOtherAxis`: `=SUM(D3:E5)`, move column E to index 2 → `=SUM(C3:E5)`.
  - `referenceBeforeAColonIsNotRewrittenAlone`: `=SUM(C3:LOG10(2))`, insert a column at A → unchanged.
  - `addingASheetWhoseTitleDiffersOnlyInCaseIsRejected`: `"journal"` beside `"Journal"` → `.rejected("A sheet with the name \"journal\" already exists. Please enter another name.")`; titles unchanged.
  - `absoluteRangeFollowsAnInsert` (`=SUM($C$3:$E$3)`, insert at A → `=SUM($D$3:$F$3)`), `deletingAnInnerColumnShortensARange` (`=SUM(C3:E3)`, delete D → `=SUM(C3:D3)`), `movingARowMovesARangeOnIt` (`=SUM(C3:E3)`, move row index 2 to 5 → `=SUM(C6:E6)`).
- [ ] **Step 2: Run** suite `InMemorySpreadsheetTests`. Expected: the first three FAIL; the last three pass (they pin existing behaviour).
- [ ] **Step 3: Implement** the interfaces.
- [ ] **Step 4: Run the whole unit suite.** Expected: all pass.
- [ ] **Step 5: Commit**: "Swap only the edited axis of an inverted range, keep half ranges whole, and compare sheet titles ignoring case"

### Task 8: Adapter carry-over (model: sonnet)

Carry-over *Adapter*; Decision 13.

**Files:**
- Modify: `Google/GoogleSheetsGateway.swift` (`update(_:in:)`), `Google/SheetsRequests.swift`
- Test: `GoogleSheetsGatewayTests.swift`

**Interfaces:**
- `update(_:in:)` stores a batch's grid only when the map still holds the grid the batch was built from; any other stored grid, even one equal to the result, is forgotten.
- `SheetsRequests.formatResetFields: String`: the existing mask, its comment naming the Sheets API v4 `CellFormat` reference (every `userEnteredFormat` field but `numberFormat`); every reset uses it.
- `SheetsRequests` helpers the gateway does not call become `private`; the `updateCells` continuation is aligned.

- [ ] **Step 1: Write the tests:**
  - `transportCancellationErrorThrowsCancellation`: `transport.enqueue(CancellationError())` → `CancellationError`.
  - `readDuringTheBatchThatEqualsItsResultIsForgotten`: warm `Students` at 3 rows; `batchUpdate([.insert(.rows, at: 3, …)])` with its reply held; meanwhile `readRows(sheets: ["Students"])` answers `rowCount: 4`; release; the next `.insert(.rows, at: 4, …)` is preceded by an info request.
  - `batchOverAForgottenSheetMapLeavesItForgotten`: while a batch's reply is held, a request that makes the gateway forget the spreadsheet's sheets runs (as existing tests trigger `forgetSheets(in:)`); release; the next batch starts with an info request.
  - Extend `batchRejectedOnceIsResentWithFreshSheetIDs` (allowed edit): the resent `copyPaste` source and destination, `updateDimensionProperties` range and `repeatCell` range have `sheetId == 9`.
- [ ] **Step 2: Run** suite `GoogleSheetsGatewayTests`. Expected: `readDuringTheBatchThatEqualsItsResultIsForgotten` FAILS; the others pass (they pin existing behaviour).
- [ ] **Step 3: Implement** the interfaces.
- [ ] **Step 4: Run the whole unit suite and a build.** Expected: all pass.
- [ ] **Step 5: Commit**: "Forget a grid a read stored during a batch, name the format reset mask, and test the adapter's remaining branches"

### Task 9: The Group roster replaces the pair (model: opus)

Design *Subject screen = Group roster*, *Defense editor* (fixed Student and Work), *Session and storage* (pair removed); UX items 6, 7, 8, 9 here; carry-over *Editor* (pair-ended items, gone with the pair; the indirect `.deleteJournal` check); Decisions 4, 7; Review Focus 1, 3, 5.

**Files:**
- Delete: `UI/Pair/` (`PairView.swift`, `PairSetupSheet.swift`, `DefenseRow.swift`), `UI/Defense/StudentPicker.swift`
- Create: `UI/Subject/RosterRowView.swift`, `UI/Subject/WorkChip.swift`, `UI/Subject/RosterGroupMemory.swift`, `UI/Common/SyncStatus.swift`, `UI/Defense/EditorHeader.swift`
- Modify: `Core/Domain/Models.swift`, `Core/WorkingCopy/WorkingCopy.swift`, `Core/Session/TeacherSession.swift`, `TeacherSession+Defenses.swift`, `Core/Sync/Pull.swift`, `Core/Session/Housekeeping.swift`, `UI/AppRouter.swift`, `UI/RootView.swift`, `UI/Subject/SubjectView.swift`, `UI/Defense/DefenseEditor.swift`, `UI/Defense/GradePicker.swift` (`WrappingRow` internal), `UI/Common/UserMessage.swift`, `App/AppModel.swift`, `App/UITestSeed.swift`, `App/SheetCheckView.swift`
- Test: `ScreenHelperTests.swift`, `WorkingCopyFileTests.swift`, `MobileAppUITests/MobileAppUITests.swift`, the pair tests named in Step 1

**Interfaces:**
- Core: `Pair`, `WorkingCopy.pair`, `startPair`, `endPair`, `pairDefenses`, `noPair`, Pull's pair ending and Housekeeping's pair drop go; `WorkingCopy.init(from:)` no longer reads `pair`.
- `enum Route: Hashable { case subject(UUID); case student(subjectID: UUID, studentID: UUID); case students(UUID); case works(UUID); case questions(subjectID: UUID, workID: UUID) }`; `AppRouter.launchPath` goes; `RootView` starts at `[]` (`.student` gets its screen in Task 10).
- `extension GroupChoice { var label: String }`: blank Group → "No Group"; no Subgroup → the Group; a Subgroup starting with the Group's name → the Subgroup; else "\(group) / \(subgroup)".
- `struct RosterGroupMemory { init(defaults: UserDefaults = .standard); func choice(subjectID: UUID, among choices: [GroupChoice]) -> GroupChoice?; func remember(_ choice: GroupChoice, subjectID: UUID) }`: key `"roster.group.\(subjectID.uuidString)"`, JSON; a choice no longer offered → the first; none offered → nil.
- `enum SyncStatus { static func line(error: (any Error)?, pending: Int, syncsAutomatically: Bool) -> LocalizedStringResource?; static func showsBanner(for error: any Error) -> Bool }`: `showsBanner` false for retryable errors. `line`: offline → "Offline · \(n) changes saved on iPhone" ("… 1 change …"; "Offline" at 0); other retryable → "Waiting for Google Sheets · …" likewise; no error, off, n > 0 → "Sync is off · \(n) changes saved on iPhone"; no error, n > 0 → "\(n) changes waiting to sync"; else nil. Secondary style with `icloud.slash` or `icloud.and.arrow.up`.
- `struct WorkChip: View { init(mark: WorkMark, action: @escaping () -> Void) }`: name (caption, one line, scales to 0.8) over the value: a Grade in a filled capsule, a share or score plain and monospaced, "—" for none, `checkmark` for `""`; "×\(n)" when attempts > 1; at least 44 × 44; identifier `"chip"`. `static func accessibilityText(for mark: WorkMark) -> String`: `"Lab 2, 1.5 of 2 answered, attempt 2"`, `"Lab 1, grade 8, attempt 1"`, `"Lab 1, score 7, attempt 1"`, `"Lab 2, not defended"`.
- `RosterRowView(row: RosterRow, openStudent: () -> Void, openWork: (Work) -> Void)`: the name as a button with a chevron over a `WrappingRow` of chips; a pending row shows `icloud.and.arrow.up` labelled "Waiting to sync"; context menu "Open Student".
- `SubjectView` (connected) is the design's roster: rows, `.searchable`, the Group `Menu` and the `SyncStatus` line in the header, a banner only when `showsBanner`, pull to refresh; toolbar Sync (`syncNow()`, progress, no badge, identifier `"syncButton"`) and More with the design's five items; empty states "Add Students" (Add Student, Import List) and "Add a Lab" (`AddWorkSheet`); unconnected: today's connect sections, described "Connect a spreadsheet first".
- `enum DefenseEditorMode { case new(studentID: UUID, workID: UUID); case edit(DefenseRecord) }`; `struct EditorRequest: Identifiable { let id = UUID(); let mode: DefenseEditorMode }`; `DefenseEditor(model: AppModel, session: TeacherSession, subjectID: UUID, mode: DefenseEditorMode)`, titled with the Work's name; `EditorHeader` shows the Student, Group / Subgroup and the Work's earlier attempts. An unlisted Student or Work shows "This Student is no longer in the spreadsheet." / "This Work is no longer in the spreadsheet." in the pinned messages, and Save shows it instead of saving.
- DEBUG: `enum UITestScreen: String { case roster }`; `AppModel.debugScreen: UITestScreen?` from `-UITestOpen <value>`; `UITestSeed.seedDefenses(_ session: TeacherSession) async throws` (`-UITestDefenses`): Ivanova Anna Lab 1 grade 8; Petrov Ivan Lab 1 answered + half; Petrov Ivan Lab 1 again, grade 6. `UITestSeed.path(for: UITestScreen, session: TeacherSession) -> [Route]`: `roster` → `[.subject(id)]`. The pair seeds and their three launch arguments go; `removePetrov` becomes `removePetrovByHand` (Task 10).

- [ ] **Step 1: Write the failing tests:**
  - `ScreenHelperTests` (delete the three `launchPath` tests, an allowed edit):
    - `groupChoiceLabels`: `("21-1", nil)` → `"21-1"`; `("21-1", "21-1/1")` → `"21-1/1"`; `("ИП-21", "1")` → `"ИП-21 / 1"`; `("", nil)` → `"No Group"`.
    - `rememberedGroupIsChosenAgain`, `rememberedGroupGoneFallsBackToTheFirst` (with `UserDefaults(suiteName: UUID().uuidString)!`).
    - `quietLineForOffline`: `(.offline, 5, on)` → "Offline · 5 changes saved on iPhone"; `(.offline, 1, on)` → "Offline · 1 change saved on iPhone"; `(nil, 2, off)` → "Sync is off · 2 changes saved on iPhone"; `(nil, 0, on)` → nil.
    - `bannerOnlyForProblemsTheTeacherMustFix`: `.offline`, `.rateLimited`, `.temporarilyUnavailable` → false; `.notSignedIn`, `.sheetNotFound("Journal")`, `.permissionDenied` → true.
    - `chipReadsItsMeaning`: the four strings above.
  - `WorkingCopyFileTests.version1FileWithAPairOpens`: a `"version": 1` file with a `"pair"` object and one Subject with one pending operation → the Subject opens, `pendingChangeCount == 1`.
  - Pair tests (allowed edits): delete `pairListsOnlyThisPair`, every remaining `startPair`/`endPair` line and `pair` assertion (a `pairDefenses()` count becomes a `studentDefenses` count), and `noPair` in `UserMessageTests`; `removedWorkEndsPairAndRefusesDefenses` → `removedWorkRefusesDefenses`; `defenseOfARemovedStudentStaysInThePairAndCanBeDeleted` → `defenseOfARemovedStudentStaysAndCanBeDeleted`, read through `studentDefenses`, expecting `studentName == "Petrov Ivan"` and, offline right after `deleteDefense`, `pendingChangeCount == 1` (carry-over *Editor*).
  - UI (delete `testSetUpAPair`, `testRemovedStudentDefenseStaysAndIsNotOpenable`, `testPairEndingKeepsTheOpenEditor`):
    - `testRecordOneDefenseFromTheRoster` (offline): open the Subject; in Petrov Ivan's row tap the chip labelled "Lab 2, not defended"; the editor's title is "Lab 2"; Add Question, pick the prepared question, Answered, Save → that chip reads "Lab 2, 1 of 1 answered, attempt 1" and a text matching `Offline · [0-9]+ changes? saved on iPhone` exists.
    - `testRosterAtTheLargestTextSize` (`-UITestDefenses -UITestOpen roster -UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`): every `"chip"` element is hittable once scrolled to, with `frame.maxX <= app.windows.firstMatch.frame.maxX`.
- [ ] **Step 2: Run** suites `ScreenHelperTests`, `WorkingCopyFileTests`, then the UI tests. Expected: FAIL.
- [ ] **Step 3: Implement** the core removal; run the unit suite. Expected: PASS.
- [ ] **Step 4: Implement** the screens, routes, editor changes and seeds; export localizations.
- [ ] **Step 5: Run the unit suite, the UI tests, a build and the linter; screenshot** `roster` (light, dark, largest size) and the editor opened from a chip. Expected: all pass, linter clean.
- [ ] **Step 6: Commit**: "Replace the pair with a Group roster whose chips start a Defense of that Student on that Work"

### Task 10: The Student screen, Remove Student, and the Students list (model: sonnet)

Design *Student screen*, *Removed Students*; UX items 1 (Defense and Student rows), 2, 6, 8, 9; Decisions 5, 10.

**Files:**
- Create: `UI/Student/StudentView.swift`, `UI/Student/AttemptRow.swift`
- Modify: `UI/RootView.swift`, `UI/Subject/RosterRowView.swift`, `UI/Lists/StudentsView.swift`, `UI/Defense/DefenseEditor.swift`, `App/UITestSeed.swift`, `App/AppModel.swift`
- Test: `ScreenHelperTests.swift`, `MobileAppUITests/MobileAppUITests.swift`

**Interfaces:**
- `StudentView(model: AppModel, session: TeacherSession, subjectID: UUID, studentID: UUID)` for `Route.student`, laid out as the design's *Student screen*: title the full name ("Removed Student" when unknown), first header "Group · Subgroup", a section of `AttemptRow`s per `WorkDefenses` ("Removed Work" for `work == nil`), "New Defense" per listed Work while the Student is listed. Attempts of listed Works: tap → editor `.edit`; swipe Delete (no destructive role) and context menu (Open, Delete Defense), confirmed by "Delete this Defense?". More: Open in Google Sheets, Remove Student. Remove confirmation: "Remove \(name)?" / "They leave the Students sheet and the Summary. Their Defenses stay in the Journal." / "Remove Student"; then the screen pops.
- `static func removalBlock(isConnected: Bool, hasPendingChanges: Bool) -> LocalizedStringResource?` on `StudentView`: "Connect a spreadsheet first" / "Sync this Student's Defenses first" / nil; non-nil disables Remove Student and shows as the last section's footer.
- `AttemptRow(record: DefenseRecord, timeZone: TimeZone)`: "Attempt \(n)" and the date; the value (the `WorkChip` grade badge when `record.grade != nil`, else plain); the note's first line, secondary. `static func accessibilityText(for record: DefenseRecord) -> String`: `"Attempt 2, 2026-09-15, 1.5 of 2 answered"`, `"Attempt 1, 2026-09-15, grade 8"`.
- `DefenseEditor` read-only (Decision 10) when the record's Student or Work is unlisted: controls disabled, no Save, no Add Question bar; Delete Defense while the Work is listed.
- `RosterRowView`'s context menu adds "Remove Student" (same confirmation).
- `StudentsView`: rows are `NavigationLink(value: .student(…))` with the same context menu; a last section "Removed from the spreadsheet" lists `removedStudents` (name or "Removed Student"); More adds "Open in Google Sheets"; footer "Rename Students or move them to another Group in the spreadsheet."
- DEBUG: `UITestScreen` adds `student` (`[.subject, .student(Petrov Ivan)]`) and `students` (`[.subject, .students]`); `-UITestRemovedStudent` runs `removePetrovByHand` after the seed Defenses.

- [ ] **Step 1: Write the failing tests:**
  - `ScreenHelperTests.attemptReadsItsMeaning` (the two strings) and `removalSaysWhyItIsDisabled` (the three cases).
  - UI `testStudentScreenListsEveryAttempt` (`-UITestDefenses -UITestOpen student`): elements labelled starting "Attempt 1" and "Attempt 2" exist; tapping "Attempt 2…" opens the editor with "Grade 6" selected.
  - UI `testRemoveAStudentFromTheirScreen` (`-UITestDefenses -UITestOpen student`): More → Remove Student → "Remove Student" → the roster has no "Petrov Ivan".
  - UI `testRemovedStudentIsListedAndReadOnly` (`-UITestDefenses -UITestRemovedStudent -UITestOpen students`): header "Removed from the spreadsheet" with "Petrov Ivan"; his screen has no "New Defense"; an attempt opens without `saveDefense`.
- [ ] **Step 2: Run** suite `ScreenHelperTests` and the UI tests. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces; export localizations.
- [ ] **Step 4: Run the unit suite, the UI tests, a build and the linter; screenshot** `student` (light, dark, largest size), the Remove confirmation, and `students` with `-UITestRemovedStudent`. Expected: all pass, linter clean.
- [ ] **Step 5: Commit**: "Add the Student screen with every attempt, Remove Student with its reasons, and open Students from the list"

### Task 11: The Defense editor: grade-only, a bank that stays open, scores in one tap (model: sonnet)

UX items 1 (asked questions), 3, 4, 5, 8; carry-over *Editor* (case-insensitive match, duplicate IDs, `GradePicker` padding); Decision 9.

**Files:**
- Create: `UI/Defense/Chips.swift`
- Modify: `UI/Defense/DefenseDraft.swift`, `DefenseEditor.swift`, `QuestionRow.swift`, `QuestionBankSheet.swift`, `GradePicker.swift`, `UI/Student/StudentView.swift` (debug presentation), `App/UITestSeed.swift`
- Test: `DefenseDraftTests.swift`, `MobileAppUITests/MobileAppUITests.swift`

**Interfaces:**
- `DefenseDraft.studentID: UUID`; `init(studentID: UUID, questions:grade:note:)`; `DraftProblem` is `.noQuestionOrGrade` (no questions and no Grade) and `.unmarked(count:)`; its label "Add a question or a grade".
- `DefenseDraft(editing:preparedQuestions:)` follows Decision 9.
- `Chips.swift`: `WrappingRow` and `func chip(isChosen: Bool, shape: ButtonBorderShape) -> some View` (moved from `GradePicker.swift`); `ScoreChips(score: Binding<Int?>)`: circle chips 1–10, smaller than the grade chips, at least 44 pt, labels "Score \(n)". `GradePicker`: `@ScaledMetric(relativeTo: .body) private var stylePadding: CGFloat = 14`.
- `QuestionRow`: Answered / Half / No segments and `ScoreChips`, both always visible, each clearing the other; at accessibility sizes the segments are `checkmark.circle` / `circle.lefthalf.filled` / `xmark.circle` labelled "Answered" / "Half" / "Not answered"; a visible red `minus.circle.fill` ("Remove Question"); swipe Remove stays.
- `QuestionBankSheet(session:subjectID:workID:asked: [DraftQuestion], add:perform:)`: picking adds and ticks without closing; typed text is added, the field cleared, the text listed ticked under "Added"; `Done` (confirmation placement) closes; no Cancel.
- DEBUG: `UITestScreen` adds `editor` (Student screen of Petrov Ivan presenting a new Defense on Lab 2) and `bank` (the same with the bank open), read once from `model.debugScreen`.

- [ ] **Step 1: Write the failing tests** in `DefenseDraftTests` (allowed edits: delete `emptyDraftNeedsAStudentFirst`; `studentWithoutQuestionsNeedsAQuestion` → `emptyDraftNeedsAQuestionOrAGrade` expecting "Add a question or a grade"; `editingMatchesPreparedQuestionsByText` → `editingMatchesPreparedQuestionsExactly`; give every draft a `studentID`):
  - `gradeAloneCanBeSaved`: no questions, grade 8 → `problems.isEmpty`, `inputs(knownPreparedIDs: []) == []`.
  - `editingMatchesPreparedQuestionsExactly`: bank "what is a session?" vs record "What is a session?" → `.asked("What is a session?")`; bank "Gone?" vs record " Gone? " → `.prepared`.
  - `editingMatchesOnePreparedQuestionOnce`: two records "Why?", one bank "Why?" → `[.prepared(id), .asked("Why?")]`.
  - UI `testQuestionBankStaysOpen` (`-UITestDefenses -UITestOpen bank`): tap "What does a PHP session store?" → an "Asked" image appears, the "Add Question" bar stays; type "What is a cookie?", Add → the field is empty and the text is listed; Done → the editor lists both.
  - UI `testScoreInOneTap` (`-UITestDefenses -UITestOpen bank`): pick the prepared question, Done, tap "Score 7" → `saveDefense`'s label is "Save".
  - UI `testGradeOnlyDefenseSaves` (`-UITestDefenses -UITestOpen editor`): "Grade 9", Save → the editor closes and an element labelled "Attempt 1, …, grade 9" exists.
- [ ] **Step 2: Run** suite `DefenseDraftTests` and the UI tests. Expected: FAIL.
- [ ] **Step 3: Implement** the draft changes; run `DefenseDraftTests`. Expected: PASS.
- [ ] **Step 4: Implement** the screen changes; export localizations.
- [ ] **Step 5: Run the unit suite, the UI tests, a build and the linter; screenshot** `editor` with a scored question (light, dark, largest size) and `bank` after two adds. Expected: all pass, linter clean.
- [ ] **Step 6: Commit**: "Save a Defense with a grade only, keep the question bank open, score in one tap, and remove questions visibly"

### Task 12: Visible deletes for Prepared Questions, Import needs a Group, and the form guards (model: sonnet)

Design *Prepared Questions*; UX items 1, 9, 10; carry-over *Screens*; Decision 6.

**Files:**
- Modify: `UI/Lists/PreparedQuestionsView.swift`, `UI/Defense/QuestionBankSheet.swift`, `UI/Lists/ImportStudentsSheet.swift`, `UI/Lists/AddStudentSheet.swift`, `Core/Session/TeacherSession+Lists.swift`, `Core/Session/TeacherSession.swift` (error case), `UI/Common/UserMessage.swift`, `App/UITestSeed.swift`
- Test: `ListEditingTests.swift`, `UserMessageTests.swift`, `MobileAppUITests/MobileAppUITests.swift`

**Interfaces:**
- `TeacherSessionError.emptyGroup`, thrown by `importStudents` and `addStudent` for a blank normalized Group; `UserMessage` "Enter a Group."
- `PreparedQuestionsView`: toolbar `EditButton()`; `.onDelete` opens the existing "Remove this question from the Work?" dialog; context menu "Remove"; swipe stays.
- `QuestionBankSheet`: `EditButton()` at the leading position; delete controls and context menu "Remove" only on not-asked rows.
- `ImportStudentsSheet`: Import disabled while the Group is blank, footer "Enter a Group first.". `AddStudentSheet`: Add stays enabled; the `emptyGroup` message shows under the Group fields and is announced.
- DEBUG: `UITestScreen` adds `questions` (`[.subject, .works, .questions(Lab 1)]`).

- [ ] **Step 1: Write the failing tests:**
  - `ListEditingTests.importingWithoutAGroupIsRefused` (`group: "  "` → `.emptyGroup`, nothing pending) and `addingAStudentWithoutAGroupIsRefused`.
  - `UserMessageTests`: `.emptyGroup` → "Enter a Group.", no action.
  - UI `testRemoveAPreparedQuestionInEditMode` (`-UITestOpen questions`): Edit, the row's delete control, Delete, "Remove" → "What does a PHP session store?" is gone.
  - UI `testBlankNamesAddNothing`: Add Subject with three spaces + Return → the sheet stays, no new Subject; Works → Add Work with three spaces + Return → the sheet stays, no new Work.
  - UI `testImportNeedsAGroup`: Students → Import List, a name, blank Group → Import disabled and "Enter a Group first." shown.
- [ ] **Step 2: Run** suites `ListEditingTests`, `UserMessageTests` and the UI tests. Expected: FAIL.
- [ ] **Step 3: Implement** the interfaces; export localizations.
- [ ] **Step 4: Run the unit suite, the UI tests, a build and the linter; screenshot** `questions` in Edit mode and Import with a blank Group. Expected: all pass, linter clean.
- [ ] **Step 5: Commit**: "Show an Edit mode for Prepared Questions, refuse Students without a Group, and test the blank-name guards"

### Task 13: Lab Total over the Lab cells (gated) (model: opus)

Carry-over *Lab Total: shape check and explicit Lab cells* (its Steps 7–10); runs on Task 7's fake.

**Files:**
- Modify: `Core/Domain/SummaryLayout.swift`, `Core/Sync/SummarySheet.swift`
- Test: `SummaryLayoutTests.swift`

**Interfaces:**
- `SummaryLayout.labTotalFormula(row: Int, labColumns: [Int]) -> String`: `=IFERROR(AVERAGE(D3,E3,G3),"")` over exactly the Lab columns in sheet order; no Labs → `=IFERROR(AVERAGE(""),"")`. The parameter goes from `ClosedRange<Int>?` to `[Int]` on purpose: a teacher's column between Labs is no longer averaged.
- `SummaryLayout.isAppLabTotalFormula(_:) -> Bool`: true only for `=IFERROR(AVERAGE(<args>),"")` where `<args>` is `""`, one same-row range `X<n>:Y<n>` (the old shape, rewritten), or a comma list of same-row single cells (`$` allowed) and `#REF!`; anything else is the teacher's. Spacing and quoting follow the M6 results.
- `SummaryModel.labColumns(labIDs:) -> [Int]`, worked out once after the column steps and passed to every formula of the run.

- [ ] **Step 1 (gate): check for the M6 results.** Run `grep -nE '^(#+ |- \*\*)M6 results' docs/manual-checks/google-sheets.md`. The block must give the formula text after each of the five actions of the carry-over's Step 6. **If there is no match or a formula text is missing, stop: change nothing, commit nothing, report `BLOCKED-by-gate: no M6 results in docs/manual-checks/google-sheets.md`.**
- [ ] **Step 2: Write the failing tests** in `SummaryLayoutTests` (`labTotal(_:)` takes the argument list; existing expectations such as `labTotal("D3:E3")` become cell lists, e.g. `labTotal("D3,E3")`: the only allowed edits):
  - `tweakedLabTotalFormulaStays`: the teacher sets the Lab Total to `=IFERROR(AVERAGE(D3,E3)*2,"")` and to `=IFERROR(AVERAGE(D3:E3,Z3),"")` (two rows); after adding a Lab both are unchanged.
  - `teachersColumnBetweenLabsIsNotAveraged`: the teacher inserts a column between Lab 1 and Lab 2 and types a number in it; after a sync the formula lists only the two Lab cells.
  - `oldRangeFormulaIsRewrittenAsCells`: the teacher sets the Lab Total back to `=IFERROR(AVERAGE(D3:E3),"")`; after a sync it is `=IFERROR(AVERAGE(D3,E3),"")`.
  - `formulaWithARefIsTheAppsAndIsRewritten`: `=IFERROR(AVERAGE(D3,#REF!),"")` is replaced by the current Lab cells.
- [ ] **Step 3: Run** suite `SummaryLayoutTests`. Expected: the new tests FAIL.
- [ ] **Step 4: Implement** the interfaces.
- [ ] **Step 5: Run the whole unit suite.** Expected: all pass.
- [ ] **Step 6: Commit**: "Build the Lab Total over the Lab cells only and leave a tweaked formula alone"

### Task 14: Spec amendments, manual checks, and where every carry-over item went (model: sonnet)

Design *Spec amendments*; carry-over *Docs*.

**Files:**
- Modify: `docs/specs/0001-defense-recording.md`, `docs/manual-checks/google-sheets.md`, `docs/superpowers/plans/plan-5-carry-over.md`, `docs/superpowers/plans/plan-4-carry-over.md`, `GLOSSARY.md` (only if it defines Pair)

- [ ] **Step 1: Spec** (Task 5 did the sync stories): apply the design's *Spec amendments* list (stories 21–23, the new remove-a-Student story after 15, story 25, module *UI*, story 30), plus: *Solution* (the Work chosen per Defense), story 36 (a Grade alone is enough), the facade list (roster and Student reads, remove a Student, the sync switch; no "choose Group / Subgroup / Work"), *Removed Students* (saved name), *Storage* (no "current pair"), the *Testing Decisions* UI line (record from the roster, the Student screen). A Pair entry in `GLOSSARY.md` is marked retired.
- [ ] **Step 2: Manual checks.** Rewrite S3–S6 without the pair: S3 roster (Group remembered across a relaunch; chips in Summary order, "—" where undefended), S4 record from a chip offline (quiet "Offline · 1 change saved on iPhone", no red badge; Wi-Fi back: synced), S5 "The Subject screen shows a banner", S6 the iOS 18 look. Add S7 Student screen (every attempt; edit and delete one), S8 Remove Student (Students and Summary rows go, Journal stays; refused while offline Defenses wait), S9 Sync Automatically (off: nothing syncs across a relaunch and Wi-Fi off/on; Sync syncs; on: syncs once). *Also check*: largest text size on roster and editor; Prepared Questions Edit mode; three Subjects with an access token older than an hour sync on one tap without a sign-out; in the M6 sheet, shrink a range to one column and move a range end, writing down what Sheets shows (Decision 12). Under M6, state the gate's format: a line starting `- **M6 results.**`, then one formula text per action.
- [ ] **Step 3: Carry-over maps.** In `plan-5-carry-over.md` mark each item "Done in Plan 5 (Task N)" by the carry-over line under each task heading (the pair-ended editor items: "Gone with the pair (Task 9)"); the Lab Total item "Done in Plan 5 (Task 13)" or "Waiting for the M6 results (Task 13 stopped at its gate)"; note that `labTotalFormula`'s `ClosedRange<Int>?` becomes `[Int]` on purpose. In `plan-4-carry-over.md`'s Task 6 note add "a row inserted at index 0 inherits nothing".
- [ ] **Step 4: Run the whole unit suite, the UI tests and the linter.** Expected: all pass, linter clean.
- [ ] **Step 5: Commit**: "Amend the spec for the roster, record the Plan 5 manual checks, and map every carry-over item"

## Closing reviews

Not implementer tasks: after Task 14 the controller runs both on the whole branch (`git diff main...HEAD` and the running app), each on the **Fable** model. Every Critical or Important finding goes into the final fix wave (fix tasks reviewed like any task); Minor findings go to a `plan-6-carry-over.md`.

1. **UX review.** The app against iOS UX practice and "comfortable to use during a class": roster, Student screen, editor and question bank, every delete path, sync states (synced, pending, offline, sync off, a real problem), dark mode, the largest Dynamic Type size, the iOS 18 and iOS 26+ looks. It takes its own simulator screenshots (iOS 27 and iOS 18) through the DEBUG launch paths into `<workspace>/screens/closing-ux/`, and counts the taps for "Lab 2, then Lab 3, then Lab 6, then a retake of Lab 1" in one class.
2. **Performance and battery review.** Main-thread work in `roster`, `studentDefenses` and the editor; roster re-renders on unrelated session changes; working-copy saves per change; timers and retry loops (backoff, background stop, sync off); network use while idle or in the background; `NetworkWatcher`; anything that keeps the phone awake or drains the battery. Measured where possible: `PerformanceTests` medians and Instruments (Time Profiler, SwiftUI, Energy Log) with the reference data set.
