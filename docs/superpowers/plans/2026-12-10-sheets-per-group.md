# Sheets per Group Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the one Summary with a styled sheet per Group titled `<Subject>-<Group>`, give new connections Subject-prefixed hidden service sheets, make questions typed in Google Sheets load (or say why not), and confirm a sign-in on the Subjects screen.

**Architecture:** The Summary engine (`SummarySheet`) becomes `GroupSheets`, which runs today's per-sheet layout once per Group sheet with the Group as a filter on Students; it reads every Group sheet in one tolerant request and creates missing ones with `addSheets`. The connection gains a title style (old "spaced" titles kept for old connections, new "joined" `<Subject>-<Sheet>` hidden ones), which bumps the working copy to version 3. Styling is set by the gateway when a Group sheet is created and re-applied by one `SheetChange.restyle` inside the same batch whenever a layout inserts a row or column. Core is driven through `TeacherSession` + `InMemorySubjectSpreadsheet` (`TestWorld`), the adapter through `GoogleSheetsGateway` + `StubTransport`.

**Tech Stack:** Swift 6, SwiftUI (iOS 18 API surface, iOS 26+ glass only in `UI/Style/Glass.swift`), Swift Testing, XCTest UI tests, Google Sheets API v4.

**Spec:** `docs/superpowers/specs/2026-12-10-sheets-per-group-design.md` (binding). It amends `docs/specs/0001-defense-recording.md` and `docs/superpowers/specs/2026-12-09-defenses-by-student-design.md`. Style reference: `docs/superpowers/references/teacher-sheet-style.webp`.

## Decisions I made (spec gaps)

1. **Order:** Group sheets (Tasks 3–4) come before the prefixed service sheets (Task 5). A Group sheet's title needs only the Subject's name, which the engine already has from the Subject's state. Doing the titles first would have meant a throwaway prefixed Summary.
2. **A new spreadsheet opens on `<Subject>-No Group`**, a visible, styled, empty Group sheet. Google refuses a spreadsheet whose every sheet is hidden, and the ruling hides all four service sheets.
3. **Group sheets are found again by title** from a list kept in the working copy (`SubjectState.groupSheetTitles`) plus the Groups the Students have now. The app sends no metadata request per sync. A Group sheet that is missing (renamed or deleted by hand) is **recreated** on the next layout and filled from the phone's Defenses, with no banner: recreating it is the fix, and the renamed sheet keeps the teacher's data.
4. **Title clashes:** Groups whose sheet titles are equal ignoring case share one sheet, titled after the first of them in sorted order. Google rejects titles that differ only in case. A Group sheet title equal (ignoring case) to one of the connection's service sheet titles gets ` (Group)` appended.
5. **A Group with no Students left:** its layout deletes the app's rows of the Students who left and changes no columns. After that the app forgets the sheet and never writes to it again unless the Group gets Students.
6. **Restyling** runs after any inserted row or column of a Group sheet, not only after Lab columns. An inserted row loses its font and borders through the gateway's format reset. The restyle travels in the same batch, so it costs no request.
7. **Header fill comes from the banding's header colour**, and banding and the basic filter use ranges that are open to the right and downwards. Columns and rows the app adds later are covered without updating them. Whether Google accepts an unbounded banded range is manual check S16.
8. **A new Group adds one `addSheets` request** to the sync that first meets it. The first pull of the reference lists may send 3 write batches instead of 2. Saving a Defense and every later sync send the same requests as today.
9. **`readContents` reads several sheets** and gives `nil` for a missing one. It replaces the one-sheet read, so the gateway keeps eight operations. The Google adapter needs two extra requests only when a sheet is missing.
10. **Questions:** column B keeps holding the Work's ID after the app resolves a typed name, so renames stay safe; only its header reads `Work`. An existing sheet whose header still reads `ID | Work ID | Text` gets it rewritten by the next pull, in the ID batch. The app skips without reporting a row whose Work and Text are both blank (a question cleared by hand).
11. **Skipped question rows** are kept in memory per Subject, replaced by each pull. Every Work's Prepared Questions screen shows all of the Subject's skipped rows, since a row with an unknown Work belongs to no Work.
12. **The sign-in confirmation** shows for sign-ins started from the account menu, which lives on the Subjects screen. A sign-in from a banner is confirmed by that banner going away.
13. **`createSpreadsheet` sends a second request** (the styling batch) when it creates a styled sheet.

## Global Constraints

- **Platform:** `IPHONEOS_DEPLOYMENT_TARGET` stays `18.0`; Xcode 27.2 / iOS 27 SDK; Swift 6, default isolation `MainActor`. Test suites are `@MainActor`.
- **Project file:** synchronized folders. Create, rename and delete files on disk and never edit `project.pbxproj`. In **Files** lists, `App/`, `Core/`, `Google/` and `UI/` paths are under `MobileApp/`; test files are under `MobileAppTests/` (UI tests under `MobileAppUITests/`).
- **Sheet titles (spec rulings):** separator `-` without spaces, Subject name as typed: `<Subject>-<Group>`, `<Subject>-No Group`, `<Subject>-Students`, `<Subject>-Works`, `<Subject>-Questions`, `<Subject>-Journal`. Service sheets of new connections are created hidden. Old connections keep their titles and their old `Summary` untouched: the app never writes to, deletes, hides or restyles it.
- **Never write to, delete, or restyle a sheet the app did not create.** A sheet whose title matches but whose header rows are not the app's stops the layout: `TeacherSessionError.sheetLayoutDamaged(<title>)`.
- **Group sheet layout:** column A hidden (IDs), row 1 hidden (Work IDs and `LAB_TOTAL`), visible header row 2 `Full Name | <Labs…> | Lab Total | <Individual Work>`, Students from row 3 by surname, Works from column C (`SummaryLayout.firstWorkColumn == 2`). There is no Group column. Cell value, note, white background on change, Lab Total formula and override, row and column order: as the spec says for the Summary, per Group sheet.
- **Style (spec *Style*; sampled from the reference):** header fill **`#356854`**, header text white (`#FFFFFF`) bold, band colours `#FFFFFF` / `#F6F8FA`, thin solid borders `#B7B7B7`, font `Roboto Mono` on the whole sheet, basic filter from the header row, frozen 2 rows (hidden ID row + header) and 2 columns (hidden ID + Full Name). It is applied only at creation and by `.restyle` in a batch that inserted rows or columns into that sheet; a Defense push never restyles. A changed Work cell still gets a white background.
- **No extra requests on every sync:** a Defense save on the reference data set costs at most 2 reads and 1 write batch, as today (`savingDefenseCostsAsManyRequestsForAnyNumberOfStudents`).
- **Questions sheet header:** `ID | Work | Text`. A Work matches by ID, or by name ignoring case and extra spaces.
- **Working copy:** `WorkingCopy.currentVersion` is `3` from Task 5 on. Version 1 and 2 files open; their connections keep their old titles.
- **Glass only through `UI/Style/Glass.swift`.** No other file contains `#available(iOS 26`, `glassEffect`, `GlassEffectContainer`, `.glass` or `.glassProminent`. Glass only on controls or notices floating over content; text on glass `.primary`.
- **Linter:** a task that changes SwiftUI ends with `python3 "/Users/itusm02/Library/Application Support/Claude/local-agent-mode-sessions/67a13683-30fb-478d-b43a-8b9d90a4cac4/f101c8c2-625a-4df8-8342-768eedfc9700/rpm/plugin_01MggAL7vfswa18xtfQuFxia/skills/liquid-glass/scripts/check_glass.py" MobileApp --target 18.0` reporting `0 error(s), 0 warning(s)`.
- **Seams:** screens call only `TeacherSession` and `AppModel`/`GoogleAccount`. Core tests drive only `TeacherSession` + `InMemorySubjectSpreadsheet` and assert only what the teacher could observe: facade results, cells, notes, backgrounds, formulas, sheet titles, hidden flags and the fake's style record. Adapter tests drive only `GoogleSheetsGateway` + `StubTransport`. `GoogleAccount` has no unit tests. Static pure helpers of views are tested in `ScreenHelperTests`.
- **The fake behaves like Google** for every new thing the app relies on: hidden sheets, refusing a spreadsheet with no visible sheet, tolerant multi-sheet reads, the style record.
- **Facade changes return before the push**; the main thread never waits on the network. **`SyncGate` is not re-entrant.**
- **Existing tests stay green**; their only allowed edits are the migrations a task names.
- **English UI**, every string a SwiftUI literal or `LocalizedStringResource`. A task that adds strings runs `xcodebuild -exportLocalizations -project MobileApp.xcodeproj -localizationPath build/Localizations -exportLanguage en` and checks `MobileApp/Localizable.xcstrings` holds the new keys and none stale.
- **Accessibility:** icon-only buttons have labels; touch targets at least 44 × 44 pt; Dynamic Type and dark mode through system styles; no mid-word hyphenation at accessibility sizes.
- **Screen tasks** load the Skills `swiftui-app-design:swiftui-screens` and `liquid-glass:liquid-glass` before writing UI. They end with iPhone 17 (iOS 27) simulator screenshots in `<workspace>/screens/task<N>-<screen>-<variant>.png` (light, dark, `accessibility-extra-extra-extra-large`) taken with: `xcrun simctl install booted build/DerivedData/Build/Products/Debug-iphonesimulator/MobileApp.app`; `xcrun simctl launch --terminate-running-process booted com.devrdn.studentchecker -UITestFakeGateway <args>`; wait 3 s; `xcrun simctl io booted screenshot <path>`; variants via `xcrun simctl ui booted appearance dark` / `content_size …` (reset afterwards).
- **DEBUG launch paths** exist only `#if DEBUG` and only with `-UITestFakeGateway`.
- **Docs:** each task amends `docs/specs/0001-defense-recording.md` for what it changes and adds its hand checks to `docs/manual-checks/google-sheets.md` as the next `S<n>` items in the *Screens* list (S14 on).
- **Secrets:** never read or print `Config/Google.local.xcconfig`; the Client ID appears in no tracked file.
- **Commits:** no `Co-Authored-By` or other Claude attribution lines.
- **Test commands** (worktree root):
  - Unit: `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests -quiet`
  - One suite or test: `-only-testing:MobileAppTests/<Suite>` or `-only-testing:MobileAppTests/<Suite>/<test>()`.
  - UI: the same with `-only-testing:MobileAppUITests`.
  - Build: `xcodebuild build -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -quiet`

## Review Focus

1. **The teacher already has a sheet titled like a Group sheet** (they named their journal `Web development-21-1` by hand). Nothing is written into it, and the banner names the sheet. Task 4 `teachersSheetWithAGroupSheetTitleIsNeverWritten`.
2. **Group names Google would see as the same title** (`ia-21` / `IA-21`) or a Group named like a service sheet (`Students`). No refused sync: one shared sheet, or a ` (Group)` suffix. Task 4 `groupsDifferingOnlyInCaseShareASheet`, Task 5 `aGroupNamedLikeAServiceSheetGetsItsOwnSheet`.
3. **Updating the app with changes still pending from the old version** (a version-2 file with a `refreshSummaryCell` for an old connection). It opens, the change lands in the new Group sheet, and the old Summary is untouched. Task 5 `version2FileWithAPendingCellPushesToTheGroupSheet`.
4. **The teacher renames or deletes a Group sheet between syncs.** The next Defense still syncs, the sheet comes back filled from the phone, and the renamed one is untouched. Task 4 `renamedGroupSheetIsRecreated`.
5. **A question row the teacher cleared by hand** (only the hidden ID left) and a question of a Work removed from Works. The first is not reported; the second says its Work is gone instead of showing a UUID. Task 1 `clearedQuestionRowIsNotReported`, `questionOfARemovedWorkIsReported`.

---

### Task 1: Questions typed in Google Sheets: diagnosis and fixes (model: opus)

Spec *Goals → Question import works*; teacher item 4.

**Files:**
- Create: `MobileAppTests/QuestionImportTests.swift`
- Modify: `Core/Sync/ListSheets.swift` (`QuestionsSheet.decode`), `Core/Sync/Pull.swift`, `Core/Gateway/SheetLayout.swift` (Questions header), `Core/Session/TeacherSession.swift` (skipped rows storage, cleared in `disconnect` and `removeSubject`), `UI/Lists/PreparedQuestionsView.swift`, `App/UITestSeed.swift`, `App/AppModel.swift` (launch argument), `docs/specs/0001-defense-recording.md`, `docs/manual-checks/google-sheets.md`
- Test: `QuestionImportTests.swift`, `PullingListsTests.swift` (`questionWorkNameIsResolved`: the orphan row is now also reported; allowed edit), `ScreenHelperTests.swift`, `MobileAppUITests/MobileAppUITests.swift`

**Interfaces:**
- Produces (in `Core/Sync/ListSheets.swift`):
  ```swift
  nonisolated struct SkippedQuestionRow: Equatable, Sendable {
      enum Reason: Equatable, Sendable { case noText, noWork, unknownWork(String), removedWork }
      let rowNumber: Int   // 1-based, as Google Sheets numbers rows
      let reason: Reason
  }
  ```
  `QuestionsSheet.decode(_ rows: [SheetRow], works: [Work], claims: inout IDClaims) -> (questions: [PreparedQuestion], skipped: [SkippedQuestionRow])`. Rules, in order: Work cell and Text both blank → skipped silently. Text blank → `.noText`. Work blank → `.noWork`. The Work cell holds an ID of no Work → `.removedWork`. No Work has that name (after `normalizedName`, ignoring case) → `.unknownWork(<normalized cell>)`.
- Produces: `TeacherSession.skippedQuestionRows(subjectID: UUID) -> [SkippedQuestionRow]`, in sheet order. It is set when a pull commits its lists, and is `[]` before any pull, after `disconnect` and after `removeSubject`. The storage is observed (a stored `private(set) var` on the `@Observable` session).
- Produces: `SheetKind.questions.headerRows == [["ID", "Work", "Text"]]`. `pullLists` adds `.writeRow([.text("ID"), .text("Work"), .text("Text")], row: 0, sheet: <Questions>)` to the ID batch when the sheet's row 1 reads exactly `["ID", "Work ID", "Text"]`.
- Produces: `PreparedQuestionsView.skippedRowText(_ row: SkippedQuestionRow) -> String` with exact copy: `Row 3: the Text column is empty.` / `Row 4: no Work is given.` / `Row 5: no Work is named “L1”.` / `Row 6: its Work is no longer in the Works sheet.`
- Produces: launch argument `-UITestSkippedQuestions`: after `UITestSeed.seed`, the teacher types `["", "Lab 9", "What is REST?"]` and `["", "Lab 1", ""]` into the Questions sheet and the seed syncs (sheet rows 4 and 5).

- [ ] **Step 1: Write the diagnosis probes** in `QuestionImportTests` (connected Subject with Works `Lab 1`). Each probe asserts the teacher's expectation: after the action, `preparedQuestions(…, workID: lab1)` lists the typed question.
  - `probeQuestionTypedUnderTheWorkIDHeader`: row `["", "What is a closure?", ""]`, `syncNow()`.
  - `probeWorkTypedWithOtherCaseAndSpaces`: row `["", "  lab   1 ", "What is a closure?"]`, `syncNow()`.
  - `probeWorkTypedAsANameThatIsNoWork`: row `["", "L1", "What is a closure?"]`, `syncNow()`.
  - `probeQuestionTypedWithinFiveMinutesOfTheLastPull`: with a `ManualSleeper` world as in `AutomaticPullTests`, the teacher types a valid row, 2 minutes pass, then `appBecameActive()` and settle.
- [ ] **Step 2: Run** `-only-testing:MobileAppTests/QuestionImportTests`. Expected: the Work-ID-header probe FAILS (the question goes nowhere and nothing says why); case/spaces PASSES (the match already ignores case and extra spaces, so this is not the cause); `L1` FAILS; the five-minute probe FAILS (no pull is due; S10 behaviour). Write the diagnosis, one line per probe with its result, into the Task 1 commit message. If any probe gives another result, stop and report to the controller before Step 3: the fixes below assume these causes.
- [ ] **Step 3: Turn the probes into the fix's tests** (same file; the probes are replaced):
  - `questionTypedUnderTheWorkHeaderIsReported`: as probe 1; no question; `skippedQuestionRows == [.init(rowNumber: 2, reason: .noText)]`.
  - `workTypedWithOtherCaseAndSpacesLoads`: as probe 2; question listed; column B of row 2 now holds Lab 1's ID; no skipped rows.
  - `workThatIsNoWorkIsReported`: as probe 3 → `[.init(rowNumber: 2, reason: .unknownWork("L1"))]`.
  - `questionWithoutWorkIsReported`: `["", "", "What is REST?"]` → `.noWork`.
  - `questionOfARemovedWorkIsReported`: question pulled; the teacher deletes Lab 1's Works row; `syncNow()` → `.removedWork` for its row.
  - `clearedQuestionRowIsNotReported`: a pulled question's B and C cleared by hand (`teacherSetRow([id, "", ""], …)`); `syncNow()` → no question, `skippedQuestionRows == []`.
  - `skippedRowsAreReplacedByTheNextPull`: report one row; the teacher fixes it; `syncNow()` → `[]` and the question listed.
  - `questionTypedWithinFiveMinutesLoadsOnDemand`: as probe 4, it is not listed after the foreground; then `refreshSubject(subject.id)` (the Load action) → listed.
  - `questionsHeaderReadsWork`: a new spreadsheet's Questions row 1 is `["ID", "Work", "Text"]`.
  - `oldQuestionsHeaderIsRewritten`: the teacher sets row 1 to `["ID", "Work ID", "Text"]`; `syncNow()` → `["ID", "Work", "Text"]`.
  - `skippedRowsGoWithTheSubject`: report a row, then `disconnect` → `[]`.
  - In `ScreenHelperTests`: `skippedRowTexts` asserts the four copy lines above.
- [ ] **Step 4: Run** the suite. Expected: build FAILS (`skippedQuestionRows` undefined).
- [ ] **Step 5: Implement** `decode`, the header row, the header rewrite and the session storage. In `pullLists`, keep `skipped` next to the lists and set it in the same place the lists are committed.
- [ ] **Step 6: Run** `QuestionImportTests`, `PullingListsTests`, `IDMatchingTests`, `ScreenHelperTests`. Expected: PASS.
- [ ] **Step 7: Screen.** Load both Skills. In `PreparedQuestionsView`:
  - Add a section headed "Not loaded from Google Sheets", shown only when `skippedQuestionRows` is not empty. One row per skipped row, with `skippedRowText` and an `exclamationmark.triangle` symbol in `.orange`. Footer: "Fix these rows in the Questions sheet, then load again."
  - Add a toolbar button "Load from Google Sheets" (`arrow.down.circle`, `.secondaryAction`). It calls `session.refreshSubject(subjectID)` in a `Task`, shows a `ProgressView` and is disabled while that runs, sends a failure to the existing `actionError` banner, and is disabled for an unconnected Subject (`session.spreadsheetURL(subjectID:) == nil`).
  - Add `.refreshable` with the same call.
  - `-UITestSkippedQuestions` in `AppModel`/`UITestSeed` as above.
- [ ] **Step 8: UI test** `testSkippedQuestionRowsAreListed`: launch with `-UITestSkippedQuestions -UITestOpen questions`. The texts `Row 4: no Work is named “Lab 9”.` and `Row 5: the Text column is empty.` exist, and `app.buttons["Load from Google Sheets"]` exists (open the overflow menu if needed). Run it and the existing Prepared Questions UI tests. Expected: PASS.
- [ ] **Step 9: Docs.**
  - Spec 0001: the Questions layout becomes "hidden ID, Work (the Work's name or ID; the app writes its ID), Text". Add after story 20: "20a. As a teacher, I want questions I typed in the spreadsheet that the app cannot use listed on the Prepared Questions screen with their row and the reason, and a way to load the spreadsheet at once."
  - Manual check **S14 (Questions typed in Google Sheets):** show the hidden Questions sheet, type a question under Work/Text with a Work's name in another case, one with an unknown Work and one with no text. Within 5 minutes of the last sync tap "Load from Google Sheets" on that Work's Prepared Questions: the first appears and column B now holds an ID; the other two are listed with their row numbers and reasons; fix one and load again, and it moves up into the questions.
- [ ] **Step 10: Localizations, glass linter, whole unit suite, screenshots** (`-UITestSkippedQuestions -UITestOpen questions`: light, dark, AX XXXL).
- [ ] **Step 11: Commit**: "Load questions typed in Google Sheets and list the rows the app cannot use", with the diagnosis lines in the body.

### Task 2: Sign-in confirmation (model: sonnet)

Spec *Goals → Sign-in confirmation*.

**Files:**
- Modify: `UI/Subjects/AccountMenu.swift`, `UI/Subjects/SubjectsView.swift`, `App/AppModel.swift`, `UI/Style/Glass.swift`, `docs/specs/0001-defense-recording.md`, `docs/manual-checks/google-sheets.md`
- Test: `ScreenHelperTests.swift`, `MobileAppUITests/MobileAppUITests.swift`

**Interfaces:**
- Produces: `static func AccountMenu.signedInEmail(before: GoogleAccount.State, after: GoogleAccount.State) -> String?`. It returns the email only when `after` is `.signedIn(email)` and `before` is not `.signedIn`.
- Produces: `AppModel.signInNotice: String?` (the email, observed), `func showSignInNotice(email: String)`, `func clearSignInNotice()`. DEBUG launch argument `-UITestSignInNotice` calls `showSignInNotice(email: "teacher@example.com")` once the seed is in.
- Produces: `View.floatingNotice()` in `Glass.swift`. Glass branch: `glassEffect(.regular, in: .capsule)`, not interactive. Classic branch: `.bar` capsule background with a 0.5 pt `.separator` stroke, like `floatingBar()`.

- [ ] **Step 1: Write the failing tests.**
  - `ScreenHelperTests.signInConfirmationOnlyForANewSignIn`:
    - `.signedOut` → `.signedIn(email: "a@b.c")` gives `"a@b.c"`.
    - `.signedOut` → `.signedOut` (cancelled) gives `nil`.
    - `.signedIn(email: "a@b.c")` → `.signedIn(email: "a@b.c")` gives `nil`.
    - `.notConfigured` → `.notConfigured` gives `nil`.
  - UI `testSignInNoticeShowsThenGoes`: launch with `-UITestSignInNotice`. `app.staticTexts["Signed in as teacher@example.com"]` appears within 20 s and is gone within 6 s.
- [ ] **Step 2: Run** them. Expected: build FAILS.
- [ ] **Step 3: Implement.**
  - `AccountMenu.signIn()` reads `model.account.state` before and after `signIn()` and calls `model.showSignInNotice` when `signedInEmail` gives one. The rest of `signIn()` is as today.
  - The label is `person.crop.circle.fill` while signed in and `person.crop.circle` otherwise, with `accessibilityValue` "Signed in" / "Signed out".
  - `SubjectsView` shows the notice "Signed in as \(email)" (`.subheadline`, `checkmark.circle.fill` in green) as a `.floatingNotice()` capsule in `.safeAreaInset(edge: .bottom)`. A `.task(id:)` on the notice sleeps 3 s and then calls `clearSignInNotice()`.
  - The notice posts `AccessibilityNotification.Announcement` with the same text. The transition is `.opacity` under Reduce Motion, otherwise `.move(edge: .bottom).combined(with: .opacity)`.
  - A failed or cancelled sign-in shows nothing new.
- [ ] **Step 4: Run** the two tests and the whole UI suite. Expected: PASS.
- [ ] **Step 5: Docs.**
  - Spec 0001, after story 1: "1a. As a teacher, I want the app to say my sign-in worked, so that I know syncing can start."
  - Manual check **S15 (Sign-in confirmation):** sign in from the account menu. "Signed in as <email>" shows at the bottom of Subjects and goes away by itself after about 3 s, and the account icon is filled. Cancel Google's sheet: nothing shows. With VoiceOver on, the confirmation is read.
- [ ] **Step 6: Localizations, glass linter, screenshots** (`-UITestSignInNotice`: light, dark, AX XXXL).
- [ ] **Step 7: Commit**: "Say on the Subjects screen that the sign-in worked"

### Task 3: Several sheets' contents in one read (model: sonnet)

Groundwork for Task 4: one request reads every Group sheet, and a missing one is not an error.

**Files:**
- Modify: `Core/Gateway/SubjectSpreadsheetGateway.swift`, `Core/Gateway/InMemorySubjectSpreadsheet.swift`, `Google/GoogleSheetsGateway.swift`, `Core/Sync/SummarySheet.swift` (call site only), `docs/specs/0001-defense-recording.md` (gateway list)
- Test: `GoogleSheetsGatewayTests.swift`, `InMemorySpreadsheetTests.swift`

**Interfaces:**
- Produces, replacing `readContents(sheet:in:)`:
  ```swift
  /// Every cell's content per sheet, in the order of `sheets`, a formula as its formula; nil for a title the
  /// spreadsheet has no sheet of. One request when every sheet exists; an empty list makes no request.
  func readContents(sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[[CellContent]]?]
  ```
  - Fake: one logged read (titles joined with ", ").
  - Google: one `spreadsheets.get` with one range per title. On a 400 it asks `info(of:)` once. If a title is missing it re-reads only the existing titles (no re-read when none exist) and gives `nil` for the missing ones. With nothing missing, the 400 is `.rejected` as today.
- `SummarySheet` calls `readContents(sheets: [sheet], in:)[0]`, and `nil` throws `GatewayError.sheetNotFound(sheet)`, so behaviour stays as today until Task 4.

- [ ] **Step 1: Write the failing tests.**
  - `InMemorySpreadsheetTests.readContentsOfSeveralSheetsWithAMissingOne`: titles `[Summary, Gone, Journal]` → `[rows, nil, rows]`; `reads.count` +1.
  - `GoogleSheetsGatewayTests.readContentsOfSeveralSheetsIsOneRequest`: two ranges in one GET; formulas kept.
  - `readContentsGivesNilForAMissingSheet`: 400, then info listing only `Summary`, then a re-read of `Summary` → 3 requests; result `[rows, nil]`.
  - `readContentsOfOnlyMissingSheetsSkipsTheReRead`: 400 + info → 2 requests, all `nil`.
  - `readContentsOfNoSheetsSendsNothing`.
  - Migrate `readContentsKeepsFormulasAndTypes` and line 997's caller to the new signature (allowed edit).
- [ ] **Step 2: Run** both suites. Expected: build FAILS.
- [ ] **Step 3: Implement** in the protocol, the fake (`withSheet` lookup without throwing) and the adapter (reuse `readGrids`).
- [ ] **Step 4: Run** the whole unit suite. Expected: PASS.
- [ ] **Step 5: Docs:** in spec 0001 *Subject Spreadsheet gateway*, "read every cell of one sheet" becomes "read every cell of several sheets as content, formulas as formulas, a missing sheet as none".
- [ ] **Step 6: Commit**: "Read several sheets' contents in one request, a missing sheet as none"

### Task 4: One sheet per Group (model: opus)

Spec *Goals → Group sheets, New Group, Group change, A Group with no Students left*; *Existing spreadsheets*; *Anti-goals*.

**Files:**
- Rename: `Core/Sync/SummarySheet.swift` → `Core/Sync/GroupSheets.swift` (type `SummarySheet` → `GroupSheets`)
- Create: `MobileAppTests/GroupSheetsTests.swift`
- Modify:
  - `Core/Gateway/SheetLayout.swift` (`SheetKind` loses `.summary`; `GroupSheetLayout`)
  - `Core/Domain/SummaryLayout.swift` (`firstWorkColumn = 2`, doc comments)
  - `Core/WorkingCopy/WorkingCopy.swift` (`groupSheetTitles`)
  - `Core/Sync/Push.swift`, `Core/Sync/Pull.swift`
  - `Core/Session/TeacherSession.swift` (error case, four sheets on connect, titles cleared on connect and disconnect)
  - `UI/Common/UserMessage.swift`
  - `docs/specs/0001-defense-recording.md`, `docs/manual-checks/google-sheets.md`
- Test (migrations: Summary → the Student's Group sheet): `Support/TestWorld.swift`, `SummaryLayoutTests`, `SummaryCellTests`, `IDMatchingTests`, `OfflineSyncTests`, `SyncRetryTests`, `RemovingStudentTests`, `DeviceFootprintTests`, `PerformanceTests`, `ConnectingSubjectTests`, `UserMessageTests`, `GoogleSheetsGatewayTests` (tests that used `SheetKind.summary` use `GroupSheetLayout.newSheet(title: "Summary")`, keeping their assertions minus the Group text column)

**Interfaces:**
- Consumes: `readContents(sheets:in:)` (Task 3).
- Produces (in `SheetLayout.swift`):
  ```swift
  nonisolated enum GroupSheetLayout {
      static let noGroupName = "No Group"
      static let headerRows: [[String]]  // [["ID", "", "LAB_TOTAL"], ["", "Full Name", "Lab Total"]]
      /// "<subject>-<group>"; a blank group is "<subject>-No Group".
      static func title(subject: String, group: String) -> String
      /// headerRows, hiddenRows [0], hiddenColumns [0], no text columns.
      static func newSheet(title: String) -> NewSheet
  }
  ```
  `SheetKind` has `students, works, questions, journal`. `OutboxOperation.sheet` becomes `SheetKind?` (`nil` for `.refreshSummaryCell`; the case name stays, because it is in saved outboxes).
- Produces: `SubjectState.groupSheetTitles: [String]` (`decodeIfPresent`, default `[]`, an `init` parameter). These are the Group sheets the app lays out and reads on every layout, as the last successful layout left them. Set to `[]` by `connect` and `disconnect`.
- Produces: `TeacherSessionError.sheetLayoutDamaged(String)` (the sheet's title) replaces `summaryLayoutDamaged`. Message: "The layout of the sheet “\(title)” was changed by hand. Restore it to sync." with `.openSpreadsheet`.
- Produces (in `GroupSheets.swift`):
  ```swift
  struct GroupSheetsLayout: Equatable {
      var newSheets: [NewSheet] = []      // add with `addSheets` before `changes`
      var changes: [SheetChange] = []
      var sheetTitles: [String] = []      // Group sheets with Students: the next `groupSheetTitles`
  }
  struct GroupSheets {
      let connection: SpreadsheetConnection
      init(gateway: any SubjectSpreadsheetGateway, connection: SpreadsheetConnection, timeZone: TimeZone,
           sortedBySurname: @escaping ([Student]) -> [Student], currentState: @escaping () -> SubjectState?)
      /// Titles of the last plan's Group sheets with Students; nil before the first plan.
      private(set) var sheetTitles: [String]?
      mutating func layOutChanges(index: inout StudentWorkIndex) async throws -> GroupSheetsLayout
      mutating func cellChanges(studentID: UUID, workID: UUID, in state: SubjectState,
                                defenses: [StudentWork: [Defense]]) throws -> [SheetChange]
  }
  ```
  `TeacherSession.groupSheets(subjectID:connection:)` replaces `summarySheet(subjectID:connection:)`.
- `TestWorld.groupSheet(_ group: String, of subject: String = "Web development") -> String`, through `GroupSheetLayout.title`.

**The layout, per call** (this is what the signature and tests leave open):
1. The Students are partitioned by `GroupSheetLayout.title(subject: state.subject.name, group:)` compared case-insensitively. A partition's title is that of its first Group in `localizedStandardCompare` order.
2. Visited titles are the partitions' titles plus `state.groupSheetTitles`, deduplicated ignoring case.
3. It reads, in one `readContents`, the visited titles it has no model of. Then it takes the state again; if that state calls for titles still unread, it reads those too.
4. Per visited title:
   - `nil` and the partition has Students: it goes to `newSheets` and is modelled from `headerRows`.
   - `nil` and no Students: the title is dropped.
   - `[]` (emptied by hand): the header rows are written again, as today.
   - Otherwise the header guard (`A1 == "ID"`, `B2 == "Full Name"`) must hold, or it throws `sheetLayoutDamaged(title)`.
5. Each sheet runs today's block algorithm with the partition's Students by surname. Its target columns are the Works' columns when the partition has Students, and the sheet's current app columns when it has none (no column steps). A new row is written as `[ID, Full Name, …, Lab Total formula]`. A Student who arrives (new, returning or moved) gets the Work cells of their Defenses on the phone, with the background left as it is.
6. A per-sheet plan is skipped when its Students and the Works equal that sheet's last plan.
7. `cellChanges` finds the Student's partition title from `state.students` and gives `[]` when the Student or the Work column is not there.

**Callers:**
- `pushRun` sends `addSheets(layout.newSheets)` (no request when empty) before its batch. After each run whose batch succeeded, `pushOutbox` commits `groupSheetTitles = groupSheets.sheetTitles` when it is non-nil and the Subject is still on the same connection.
- `pullLists` does the same with the proposed state, committing `layout.sheetTitles` with the lists.
- `connectToNewSpreadsheet` creates the four service sheets; `connectToExistingSpreadsheet` checks for the four unprefixed ones.

- [ ] **Step 1: Write the failing tests** in `GroupSheetsTests`. The setup is a connected Subject: Shevchenko Taras and Bondar Oksana in `21-1`, Antonenko Ivan in `21-2`; Works Lab 1, Coursework (Individual), Lab 2. `G1 = world.groupSheet("21-1")`.
  - `eachGroupGetsItsOwnSheet`:
    - `rows(G1)` == `[["ID", "", lab1, lab2, "LAB_TOTAL", coursework], ["", "Full Name", "Lab 1", "Lab 2", "Lab Total", "Coursework"], [bondar, "Bondar Oksana"], [shevchenko, "Shevchenko Taras"]]`.
    - `cell(G1, "E3")` is `=IFERROR(AVERAGE(C3:D3),"")`.
    - Row 0 and column 0 are hidden.
    - `21-2` holds only Antonenko.
    - No sheet titled `Summary` exists.
  - `newGroupAddedInTheAppGetsANewSheet`: `addStudent(…, group: "21-3")`, then `waitForPushes()` → `Web development-21-3` lists them; nothing pending.
  - `groupTypedInTheStudentsSheetGetsASheetOnSync`.
  - `groupChangeMovesTheRowWithItsDefenses`:
    - Shevchenko gets grade 8 on Lab 1 with note "Good"; the teacher colours `C4` of G1 `.custom("green")`.
    - The teacher sets his Students row's Group to `21-2`; `syncNow()`.
    - G1 has no row for him. On `21-2` his Lab 1 cell is `.number(8)`, its note contains `Grade: 8`, and its background is `.none`.
  - `groupWithNoStudentsLeftKeepsItsSheet`:
    - The teacher appends a row `["", "Notes for 21-2"]` to `21-2`; `removeStudent(Antonenko)`; `waitForPushes()`.
    - `21-2` still exists, without Antonenko's row and with the teacher's row.
    - `addWork("Lab 3")` → G1's header gains "Lab 3" and `21-2`'s header row is unchanged.
  - `studentWithoutGroupGoesToNoGroupSheet`: the teacher types `["", "Kozak Ivan", ""]` → `Web development-No Group` lists him.
  - `oldSummaryIsLeftAlone`:
    - The teacher has a spreadsheet titled "Web development" with sheets Students, Works, Questions, Journal (app header rows) and `Summary` (old two header rows plus one Student row).
    - `connectToExistingSpreadsheet` and add Students.
    - After `syncNow()`, `Summary`'s rows and cells equal what they were, and the Group sheets exist.
  - `teachersSheetWithAGroupSheetTitleIsNeverWritten`: the teacher's sheet `Web development-21-1` holds `[["Name", "Score"]]`; `syncNow()` throws `.sheetLayoutDamaged("Web development-21-1")`, and its rows are unchanged.
  - `renamedGroupSheetIsRecreated`:
    - `teacherRenameSheet(G1 → "My 21-1")`; record a Defense for Shevchenko; `waitForPushes()`.
    - G1 exists again with his value; "My 21-1" is unchanged.
    - `syncError` is nil and nothing is pending.
  - `groupsDifferingOnlyInCaseShareASheet`: Students in `ia-21` and `IA-21` → one sheet `Web development-IA-21` (the first in sorted order) with both rows; `syncNow()` does not throw.
  - `restartStillClearsAGroupWhoseLastStudentLeft`: offline, `removeStudent(Antonenko)`; `restart()`; online, `syncNow()` → `21-2` has no Antonenko row.
  - `savingADefenseReadsEveryGroupSheetInOneRequest`: three Groups; one Defense → at most 2 reads and 1 write batch.
- [ ] **Step 2: Run** `GroupSheetsTests`. Expected: build FAILS (`groupSheet`, `sheetLayoutDamaged`).
- [ ] **Step 3: Implement** the interfaces and the layout above. Move today's per-sheet body into a private per-sheet planner fed one partition; `SummaryModel` stays private with `firstWorkColumn == 2`.
- [ ] **Step 4: Migrate the existing tests.** Every `world.sheet(.summary)` becomes the involved Student's `world.groupSheet(<group>)`. Column letters of Work and Lab Total cells move one left (the Group column is gone), and `["…", "Group", …]` drops out of header expectations.
  - Where a setup put its Students in two Groups only for variety (`SummaryLayoutTests`, `SummaryCellTests`), put them all in `21-1` so row numbers stay.
  - `deletedGroupColumnStopsLayout` is deleted.
  - `summaryLayoutDamaged` expectations become `.sheetLayoutDamaged(<G1>)`.
  - `firstPullOfReferenceListsSendsTwoBatches` becomes `firstPullOfReferenceListsSendsThreeBatches`: at most 3 write batches and 2 reads; 20 Group sheets of 25 Students each; a second sync sends none.
  - `ConnectingSubjectTests` expects four service sheets.
- [ ] **Step 5: Run** the whole unit suite and the UI suite. Expected: PASS, including the `PerformanceTests` budgets as written.
- [ ] **Step 6: Docs.**
  - Spec 0001 *Spreadsheet layout*: *Summary* becomes "*Group sheets*: one per Group, titled `<Subject>-<Group>` (`<Subject>-No Group` for Students without one): Full Name, one column per Lab, Lab Total, Individual Work". Note that a Subject connected before keeps its old `Summary`, which the app no longer writes.
  - In stories 5, 15, 15a, 17, 46–55, *Cell ownership* and *Lab Total*, "the Summary" becomes "the Student's Group sheet".
  - Add one sentence each on Group change and on a Group with no Students left, as the spec words them.
  - Manual checks: reword M2, M4–M7 and M11 from "Summary" to "the Group sheet 21-1".
  - Add **S16 (Group sheets):** add Students in two Groups and one without a Group, then sync. There is one sheet per Group plus `No Group`, each with only its Students, and an old Subject's `Summary` is unchanged. Move a Student to another Group in the Students sheet and sync: the row leaves the old sheet and appears on the new one with its values and notes, while a colour set on the old row does not follow. Rename a Group sheet and record a Defense: the sheet comes back.
- [ ] **Step 7: Commit**: "Lay out one sheet per Group instead of the Summary"

### Task 5: Subject-prefixed, hidden service sheets and working copy version 3 (model: opus)

Spec *Goals → Service sheets*; *Existing spreadsheets (migration)*; rulings on the separator and hiding.

**Files:**
- Modify:
  - `Core/Domain/Models.swift` (`SpreadsheetConnection`)
  - `Core/Gateway/SheetLayout.swift`, `Core/Gateway/SubjectSpreadsheetGateway.swift` (`NewSheet.isHidden`), `Core/Gateway/InMemorySubjectSpreadsheet.swift`
  - `Google/SheetsRequests.swift`, `Google/SheetsJSON.swift` (`NewSheetProperties.hidden`)
  - `Core/Session/TeacherSession.swift` (connect paths), `Core/Sync/GroupSheets.swift` (titles through the connection)
  - `Core/WorkingCopy/WorkingCopy.swift`, `App/UITestSeed.swift`
  - `docs/specs/0001-defense-recording.md`, `docs/manual-checks/google-sheets.md`
- Test: `Support/TestWorld.swift`, `ConnectingSubjectTests.swift`, `WorkingCopyFileTests.swift`, `InMemorySpreadsheetTests.swift`, `GoogleSheetsGatewayTests.swift`, and the literal titles in tests (mechanical)

**Interfaces:**
- Produces:
  ```swift
  nonisolated enum SheetTitleStyle: String, Codable, Sendable {
      case spaced   // before version 3: "<prefix> - <Sheet>", or "<Sheet>" without a prefix; sheets visible
      case joined   // "<prefix>-<Sheet>"; service sheets hidden
  }
  ```
  - `SpreadsheetConnection` gains `var titleStyle: SheetTitleStyle`. A custom `init(from:)` decodes a missing key as `.spaced`; the memberwise init has no default.
  - `static func title(of kind: SheetKind, prefix: String?, style: SheetTitleStyle) -> String`.
  - `func groupSheetTitle(subject: String, group: String) -> String`: `GroupSheetLayout.title`, plus ` (Group)` when it equals one of the four service titles ignoring case. `GroupSheets` uses it in place of `GroupSheetLayout.title`.
- Produces: `NewSheet.isHidden: Bool = false`. `SheetKind.newSheet(prefix: String?, style: SheetTitleStyle) -> NewSheet` sets `isHidden` for `.joined`.
- Produces in the fake:
  - `isSheetHidden(_ sheet: String, in:) -> Bool`.
  - `createSpreadsheet` and `addSheets` reject, applying nothing, a result with no visible sheet: `.rejected("You can't hide all the sheets in a document.")`.
- Produces in Google: `properties.hidden: true` for a hidden sheet in both `addSheet` and `createSpreadsheet`.
- Connecting:
  - `connectToNewSpreadsheet` makes `SpreadsheetConnection(spreadsheetID:, sheetPrefix: subject.name, titleStyle: .joined)`. It creates, in this order, the `No Group` Group sheet (visible, through `groupSheetTitle(subject:group: "")`), then the four hidden service sheets.
  - `connectToExistingSpreadsheet` picks the first that applies:
    1. All four `<Subject>-<Sheet>` exist → joined.
    2. All four bare titles exist, the spreadsheet is titled with the Subject's name, and no other Subject uses them → spaced, no prefix.
    3. All four `<Subject> - <Sheet>` exist → spaced with prefix.
    4. Otherwise joined; the missing service sheets are added hidden.
  - `ensureSheets` adds missing service sheets in the connection's own style.
- `WorkingCopy.currentVersion = 3`; the doc comment gains "Version 3 added `SpreadsheetConnection.titleStyle`: a version-2 app would read a joined connection as unprefixed sheets."
- `TestWorld.sheet(_ kind: SheetKind, of subject: String = "Web development") -> String` gives the joined title, and `connectedSubject(name, …)` passes its name. `UITestSeed` appends rows through `connection.title(of:)`.

- [ ] **Step 1: Write the failing tests.**
  - `ConnectingSubjectTests` (replacing the tests of the old rules that these replace; allowed edit):
    - `newSpreadsheetHasHiddenPrefixedServiceSheetsAndOneVisibleNoGroupSheet`: `sheetTitles == ["Web development-No Group", "Web development-Students", "Web development-Works", "Web development-Questions", "Web development-Journal"]`; the last four are hidden and the first is not; 1 write batch.
    - `sharedSpreadsheetGetsTheSubjectsOwnHiddenSheets`: the teacher's spreadsheet "Courses" with the sheet `Cloud_Computing_I2402` → four hidden `Algorithms-…` sheets added; the teacher's sheet is untouched and visible.
    - `reconnectToAJoinedSpreadsheetReusesItsSheets`.
    - `reconnectToALegacySpreadsheetKeepsItsTitles` (bare titles plus Summary; Summary untouched after sync).
    - `legacyPrefixedSheetsAreReused` (`Algorithms - Students` and the rest).
    - `aGroupNamedLikeAServiceSheetGetsItsOwnSheet`: Group `Students` → `Web development-Students (Group)`; `syncNow()` does not throw.
  - `WorkingCopyFileTests`:
    - `version2FileKeepsItsSheetTitles`: a fake spreadsheet made first (`makeSpreadsheet`) with bare Students, Works, Questions, Journal and Summary. The v2 JSON's Subject "Programming" has `"connection": {"spreadsheetID": {"rawValue": "<id>"}}`. Opening it with `FileWorkingCopyStore` and calling `syncNow()` pulls from `Students`, creates `Programming-21-1`, leaves `Summary` equal, and the saved file reads `"version": 3`.
    - `version2FileWithAPrefixedConnection` (`"sheetPrefix": "Programming"` → `Programming - Students`).
    - `version2FileWithAPendingCellPushesToTheGroupSheet`: the outbox holds `refreshSummaryCell` and the file holds a Defense → after `syncNow()`, `Programming-21-1` shows the value and `Summary` is unchanged.
  - `InMemorySpreadsheetTests.spreadsheetWithEverySheetHiddenIsRefused`.
  - `GoogleSheetsGatewayTests`: `hiddenSheetIsAddedHidden` and `hiddenSheetIsCreatedHidden` (`properties.hidden == true`; absent for a visible sheet).
- [ ] **Step 2: Run** those suites. Expected: FAIL.
- [ ] **Step 3: Implement**, then migrate the tests' literal titles (`"Students"` and the rest, read and write logs) to `world.sheet(…)`.
- [ ] **Step 4: Run** the whole unit suite and the UI suite. Expected: PASS.
- [ ] **Step 5: Docs.**
  - Spec 0001 stories 4–6 and *Spreadsheet layout*: service sheets are titled `<Subject>-<Sheet>` and created hidden, and a new spreadsheet opens on `<Subject>-No Group`. A Subject connected before keeps its titles (hiding them is left to the teacher).
  - Rewrite M2 for the new spreadsheet.
  - Add **S17 (Service sheets):** connect a new Subject to a new spreadsheet: only `<Subject>-No Group` shows; the sheet list holds the four `<Subject>-…` sheets hidden, and showing `<Subject>-Questions` works. Connect a second Subject to the same spreadsheet: its own four hidden sheets are added and nothing else changes. Update an install that had a Subject connected before: its sheets keep their names.
- [ ] **Step 6: Commit**: "Prefix and hide the service sheets of new connections; working copy version 3"

### Task 6: Group sheet style (model: opus)

Spec *Goals → Style*; *Anti-goals* (no extra requests); *Left to the builder*.

**Files:**
- Modify:
  - `Core/Gateway/SheetLayout.swift` (`GroupSheetStyle`; `GroupSheetLayout.newSheet` styled)
  - `Core/Gateway/SubjectSpreadsheetGateway.swift` (`NewSheet.isStyled`, `SheetChange.restyle`)
  - `Core/Gateway/InMemorySubjectSpreadsheet.swift`, `Core/Sync/GroupSheets.swift`
  - `Google/SheetsRequests.swift`, `Google/SheetsJSON.swift`, `Google/GoogleSheetsGateway.swift` (create path)
  - `docs/specs/0001-defense-recording.md`, `docs/manual-checks/google-sheets.md`
- Create: `MobileAppTests/GroupSheetStyleTests.swift`
- Test: `GoogleSheetsGatewayTests.swift`, `InMemorySpreadsheetTests.swift`

**Interfaces:**
- Produces:
  ```swift
  nonisolated enum GroupSheetStyle {
      static let headerFill = "#356854", headerText = "#FFFFFF", bandColors = ["#FFFFFF", "#F6F8FA"]
      static let borderColor = "#B7B7B7", fontFamily = "Roboto Mono"
      static let headerRow = 1, frozenRows = 2, frozenColumns = 2
  }
  ```
  - `NewSheet.isStyled: Bool = false`, true from `GroupSheetLayout.newSheet`.
  - `SheetChange.restyle(sheet: String)`: re-applies the cell formats (font on the whole sheet, header row text bold and white, borders over the grid as it stands at that point of the batch). Banding, filter and frozen panes are set once at creation.
- Engine: a Group sheet's planned changes end with one `.restyle(sheet:)` when they inserted a row or column into it. Nothing else emits it.
- Fake:
  ```swift
  struct FakeSheetStyle: Equatable {
      var headerFill: String, headerText: String, isHeaderBold: Bool, fontFamily: String, bandColors: [String]
      var filterFromRow: Int, frozenRows: Int, frozenColumns: Int
      var formattedGrid: GridSize   // the grid the cell formats last covered
  }
  ```
  - `sheetStyle(_ sheet: String, in:) -> FakeSheetStyle?` (nil for an unstyled sheet).
  - `private(set) var restyles: [String]` (titles, one per applied `.restyle`).
  - Creation and `.restyle` set `formattedGrid` to the current grid; inserts do not.
- Google:
  - A styled `addSheet` gets `gridProperties.frozenRowCount 2 / frozenColumnCount 2` and, after its cells and flags, `SheetsRequests.styleRequests(sheetId:grid:)`. These are the cell formats: a `repeatCell` with the font over `{sheetId}`; a `repeatCell` on row 1 with `bold` and `foregroundColorStyle`; and an `updateBorders` over rows `1..<rows` × columns `0..<columns` (SOLID, `#B7B7B7`, outer and inner). Then `addBanding` (`bandedRangeId = sheetId`, range `{sheetId, startRowIndex: 1}` with no ends, `headerColorStyle #356854`, `firstBandColorStyle #FFFFFF`, `secondBandColorStyle #F6F8FA`) and `setBasicFilter` (range `{sheetId, startRowIndex: 1}`).
  - `.restyle` in `batch` sends only the cell-format requests, with the grid the batch holds at that point.
  - `createSpreadsheet` sets the hidden and frozen properties in the create body, then sends one `batchUpdate` with `styleRequests` for each styled sheet, matching sheet IDs by title from the create response. There is no second request when nothing is styled.
  - Colours are sent as `rgbColor` of the hex divided by 255.

- [ ] **Step 1: Write the failing tests.**
  - `GroupSheetStyleTests`:
    - `newGroupSheetIsStyled`: `sheetStyle(G1)` equals the constants, with `filterFromRow 1`, frozen 2/2 and `formattedGrid == gridSize(G1)`.
    - `noGroupSheetOfANewSpreadsheetIsStyled`.
    - `serviceSheetsAreNotStyled`.
    - `addingALabKeepsTheStyle`: `addWork("Lab 3")` → `formattedGrid == gridSize(G1)`; `restyles` gained G1 once.
    - `newStudentRowIsStyled`.
    - `savingADefenseDoesNotRestyle`: `restyles` unchanged, and the cell's background is `.white`.
  - `InMemorySpreadsheetTests.restyleCoversTheCurrentGrid`.
  - `GoogleSheetsGatewayTests`:
    - `addingAGroupSheetStylesIt`: kinds after the sheet's flags are `repeatCell, repeatCell, updateBorders, addBanding, setBasicFilter`; frozen counts 2/2; banding header colour `{red: 0x35/255, green: 0x68/255, blue: 0x54/255}`; the font is `Roboto Mono`.
    - `restyleCoversColumnsInsertedEarlierInTheBatch`: an insert column, then `.restyle` → borders `endColumnIndex == columnCount + 1`.
    - `createSpreadsheetStylesItsGroupSheetInASecondRequest`.
    - `unstyledSheetsGetNoStyleRequests`.
- [ ] **Step 2: Run** them. Expected: build FAILS.
- [ ] **Step 3: Implement** the JSON types (`UpdateBorders`, `Border`, `AddBanding`, `BandedRange`, `BandingProperties`, `SetBasicFilter`, `BasicFilter`, `TextFormat`; `CellFormat.textFormat`; frozen counts in `GridProperties`), the requests, the fake record and the engine's `.restyle`.
- [ ] **Step 4: Run** the whole unit suite. Expected: PASS, `PerformanceTests` and `DeviceFootprintTests` budgets included.
- [ ] **Step 5: Docs.**
  - Spec 0001 *Spreadsheet layout* gains the style line from Global Constraints. *Cell ownership* says the app sets the Group sheet's look when it creates the sheet and when it adds rows or columns, and that a changed cell's white background overrides the banding.
  - Add **S18 (Group sheet look):** a new Group sheet has a `#356854` header with white bold text and filter arrows, Roboto Mono, thin borders, white/light-grey rows and a frozen header row and Full Name column, next to the teacher's reference. Add a Lab and a Student: the new column and row look the same and the filter and banding cover them. If Google refused the open-ended banding or filter range, write down its message. Record a Defense: only that cell turns white. A sheet the app did not create is not restyled.
- [ ] **Step 6: Commit**: "Style Group sheets like the teacher's journal at creation and when rows or columns are added"
