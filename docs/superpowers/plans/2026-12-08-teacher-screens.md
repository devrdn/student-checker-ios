# Teacher Screens Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the temporary Google Sheets check screen with the teacher's real app (Subjects, Subject, Students, Works, pair setup, the pair, the Defense editor), in Liquid Glass on iOS 26+ and the classic look on iOS 18–25, and close the carry-over items the screens need.

**Architecture:**
- **Core first.** Facade changes now return once the change is saved on the phone and push afterwards; sync errors are kept per Subject; the sync loop can be stopped. All through `TeacherSession`, tested at the existing seam.
- **Sign-in hardening.** A Sheets 401 forces one token refresh and signs the teacher out if Google still refuses; `GoogleAccount` signs out only when Google says the sign-in is dead and shows progress.
- **One look adapter.** `MobileApp/UI/Style/Glass.swift` holds every `#available(iOS 26.0, *)` check; screens call its modifiers and stay single-path.
- **Screens** live in `MobileApp/UI/<Area>/`, talk only to `TeacherSession` and `GoogleAccount` (through `AppModel`), and are navigated by one `NavigationStack` with a value path owned by `AppRouter`.

**Tech Stack:** Swift 6, SwiftUI (iOS 18 API surface plus iOS 26 glass APIs behind availability checks), Swift Testing, XCTest UI tests, GoogleSignIn-iOS (already in the project).

**Spec:** `docs/superpowers/specs/2026-12-08-plan-3-screens-design.md` (the design for this plan, approved), which builds on `docs/specs/0001-defense-recording.md` (user stories 1–61, *UI* module, *Device footprint*) and `GLOSSARY.md`. Mockup: `.superpowers/brainstorm/plan3/design-ios18-vs-ios26.html` in the main checkout. This plan also routes every item of `docs/superpowers/plans/plan-3-carry-over.md` (Task 8 records where each went).

## Global Constraints

- **Platform:** `IPHONEOS_DEPLOYMENT_TARGET` stays `18.0`. Swift 6, app target default isolation `MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`. Test suites are `@MainActor`.
- **Glass only through `MobileApp/UI/Style/Glass.swift`.** No other file contains `#available(iOS 26`, `glassEffect`, `GlassEffectContainer`, `.glass` or `.glassProminent`. No iOS 27-only API anywhere.
- **Glass rules** (design doc, *Anti-goals*): glass only on controls floating over content; never on rows, cards, lists or search results; no glass on glass; text on glass is `.primary`; at most one prominent (tinted) control per screen; system bars, toolbars and sheets get no custom background.
- **Linter:** every task that adds or changes SwiftUI files ends with
  `python3 "/Users/itusm02/Library/Application Support/Claude/local-agent-mode-sessions/67a13683-30fb-478d-b43a-8b9d90a4cac4/f101c8c2-625a-4df8-8342-768eedfc9700/rpm/plugin_01MggAL7vfswa18xtfQuFxia/skills/liquid-glass/scripts/check_glass.py" MobileApp --target 18.0`
  reporting `0 error(s), 0 warning(s)`.
- **Seams:** screens call only `TeacherSession` and `GoogleAccount` (via `AppModel`). Core tests drive only `TeacherSession` + `InMemorySubjectSpreadsheet` (`TestWorld`); adapter tests drive only `GoogleSheetsGateway` + `StubTransport`. No unit test touches `GoogleAccount`, the network or a view.
- **Existing tests stay green.** Their only allowed edits: the `waitForPushes()` calls Task 1 introduces (plus, in Task 1, assertions on `lastSyncError` right after a change, which now need the wait too); the 401 test Task 2 updates; and replacing the UI test in Task 8.
- **English UI**, sentence-style labels as in the mockup ("New Defense", "Start Pair", "Sync"). Every user-facing string is a SwiftUI literal or `LocalizedStringResource` so it lands in `MobileApp/Localizable.xcstrings`.
- **Accessibility:** every icon-only button has an accessibility label; touch targets at least 44 pt; Dynamic Type and dark mode work (system colours and text styles only, no fixed font sizes).
- **Main thread never waits on the network** (spec *Responsiveness*): no screen awaits a push or a sync before it updates or dismisses.
- **Project file:** synchronized folders; create files on disk. `project.pbxproj` is not edited.
- **Commits:** messages have no `Co-Authored-By` or other Claude attribution lines.
- **Test commands** (from the worktree root):
  - Unit: `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests -quiet`
  - One suite / test: `-only-testing:MobileAppTests/<Suite>` / `-only-testing:MobileAppTests/<Suite>/<test>()` (the `()` is required).
  - UI: same command with `-only-testing:MobileAppUITests`.
  - Build only: `xcodebuild build -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -quiet`
- **Screens are checked by eye**: each screen task ends with a screenshot of the screen on the iPhone 17 simulator (iOS 27) saved to the SDD workspace and named in the report; the classic look is checked by hand later (Task 8's manual-check section).

## Review Focus

1. **The teacher saves a Defense with no network.** The editor closes at once, the Defense shows in the pair list, the Sync badge shows pending changes, and nothing is lost when the app is closed right after. Covered by Task 1 `recordDefenseReturnsBeforeThePushFinishes` and Task 8's UI test `recordOneDefense` (fake gateway offline).
2. **A forgotten mark on a question.** Save never sends an unmarked question; it says what is missing. Covered by Task 7 `unmarkedQuestionBlocksSaving`.
3. **Two Subjects, one broken.** Subject A's renamed sheet shows on A's screen only, and B's successful push does not hide it. Covered by Task 1 `anotherSubjectsPushDoesNotClearASubjectsError`.
4. **Google refuses the token mid-semester (401).** One forced refresh, then the teacher is signed out and the screens offer Sign In; nothing pending is lost. Covered by Task 2 `unauthorizedRetriesOnceWithARefreshedToken` and `secondUnauthorizedReportsTheRejectedToken`.
5. **Starting a pair while one runs.** The teacher is asked before the running pair is replaced. Covered by Task 6's manual step and Task 8's UI test `setUpAPair` (which starts a pair over an existing one).

## Rulings made while writing this plan

1. **Facade changes return before the push.** `commitAndPush` commits and starts the push in a tracked task instead of awaiting it. `waitForPushes()` lets tests (and nothing else) wait for those pushes. Existing tests that read the fake after a change get `await session.waitForPushes()` before reading. This also settles "`recordDefense` after its Subject was removed": the record is built from the committed state, before the push.
2. **Per-Subject sync errors live next to `lastSyncError`,** which keeps its current meaning (the loop's shown failure, for the app-wide banner).
3. **The adapter learns about a rejected token through two closures** (`accessToken(forceRefresh:)` and `tokenRejected()`) instead of a reference to `GoogleAccount`, so adapter tests stay at the stub-transport seam.
4. **The Defense editor's draft (`DefenseDraft`) is a UI value type with unit tests.** It is not core and does not reach into the working copy; its tests guard the "unmarked question" rule, which a person could otherwise lose silently.
5. **UI tests use the in-memory fake,** chosen by the launch argument `-UITestFakeGateway` (Debug builds only) with a seeded Subject, as the spec's *Testing Decisions* ask.
6. **The check screen stays in Debug builds** behind the account menu, for `docs/manual-checks/google-sheets.md`.

---

### Task 1: Changes return before the push, sync errors per Subject, a loop that can stop

**Files:**
- Modify: `MobileApp/Core/Sync/Push.swift`, `MobileApp/Core/Session/TeacherSession.swift`, `MobileApp/Core/Session/TeacherSession+AutoSync.swift`, `MobileApp/Core/Session/TeacherSession+Defenses.swift`
- Test: `MobileAppTests/BackgroundPushTests.swift` (new), `MobileAppTests/SyncRetryTests.swift`; existing suites get `waitForPushes()` where they read the fake after a change

**Interfaces:**
- Produces (on `TeacherSession`):
  - `func waitForPushes() async` — returns when every push started by a change has ended.
  - `func syncError(subjectID: UUID) -> (any Error)?` — the failure of that Subject's last push or sync, nil after one that succeeded; observable.
  - `func stopSyncing()` — cancels the sync loop (syncing or waiting) and resets its bookkeeping; later requests start a new loop.
  - `pendingChangeCount(subjectID:)` (exists) is the badge value.
- Semantics change: `recordDefense`, `updateDefense`, `deleteDefense`, `addStudent`, `importStudents`, `addWork`, `addPreparedQuestion`, `removePreparedQuestion` return once the change is committed; the push runs afterwards. `lastSyncError` and the retry start keep their current rules, applied when the background push ends.

- [ ] **Step 1: Write the failing tests** in `BackgroundPushTests`:
  - `recordDefenseReturnsBeforeThePushFinishes`: online; right after `recordDefense` returns (no other await in between), the record has `attempt == 1`, `pendingChangeCount > 0` and the fake's Journal has no row yet. After `await session.waitForPushes()` the Journal has one row and `pendingChangeCount == 0`.
  - `offlineChangeStaysPendingUntilTheNetworkIsBack`: with `world.sheets.isOffline = true`, record; after `waitForPushes()` nothing is in the Journal and `pendingChangeCount > 0`; then `isOffline = false`, `try await session.syncNow()`: one Journal row.
  - `recordedDefenseSurvivesItsSubjectBeingRemovedDuringThePush`: record, then `removeSubject(…, discardingPendingChanges: true)` before `waitForPushes()`; `recordDefense` had already returned its record; `waitForPushes()` ends without a crash.
  - `subjectErrorShowsOnlyOnItsSubject`: two connected Subjects; rename A's Journal sheet in the fake; record on A and on B; after `waitForPushes()`, `syncError(A)` is `.sheetNotFound`, `syncError(B)` is nil.
  - `anotherSubjectsPushDoesNotClearASubjectsError`: as above, then another change on B pushes successfully; `syncError(A)` is still set.
  - `subjectErrorClearsWhenItsSubjectSyncs`: rename the sheet back, `syncNow()`; `syncError(A)` is nil.
  - In `SyncRetryTests`, `stopSyncingCancelsAWaitingRetry`: with `ManualSleeper`, an offline save starts a waiting retry; `stopSyncing()`; `isSyncLoopRunning` is false and resuming the sleeper syncs nothing (fake request count unchanged).
- [ ] **Step 2: Run them** (suite `BackgroundPushTests`, test `SyncRetryTests/stopSyncingCancelsAWaitingRetry()`). Expected: FAIL (missing members, or the push already done when the call returns).
- [ ] **Step 3: Implement.** `commitAndPush` commits, then appends a `Task` that runs today's push-and-error handling to a tracked list (removed when it ends); `waitForPushes()` awaits the list until it is empty. Keep a `[UUID: any Error]` map (observable) updated wherever a Subject's push or sync ends (`syncEverySubject`, the background push). `stopSyncing()` cancels `syncLoop.task` and resets `syncLoop` keeping `isInForeground`. Facade methods build their returned record from the committed state.
- [ ] **Step 4: Add `await …waitForPushes()`** to existing tests that read the fake (or `pendingChangeCount`) right after a change, and nowhere else.
- [ ] **Step 5: Run the whole unit suite.** Expected: all pass (191 + new).
- [ ] **Step 6: Commit** — "Return from changes before the push, keep sync errors per Subject, and let the sync loop stop".

### Task 2: Sign-in hardening: a 401 refreshes once, sign out only when Google says so

**Files:**
- Modify: `MobileApp/Google/GoogleSheetsGateway.swift`, `MobileApp/Google/GoogleAccount.swift`, `MobileApp/App/AppModel.swift` (wiring only)
- Test: `MobileAppTests/GoogleSheetsGatewayTests.swift`, `MobileAppTests/Support/StubTransport.swift` if it needs a token-recording helper

**Interfaces:**
- `GoogleSheetsGateway.init(transport: any HTTPTransport, accessToken: @escaping @Sendable (_ forceRefresh: Bool) async throws -> String, tokenRejected: @escaping @Sendable () async -> Void)`
- `GoogleAccount.accessToken(forceRefresh: Bool = false) async throws -> String` — `forceRefresh` refreshes even an unexpired token.
- `GoogleAccount.tokenWasRejected()` — signs out (Sheets refused a freshly refreshed token).
- `GoogleAccount.isBusy: Bool` (observable) — true while a sign-in or restore flow runs.
- Produces for Task 4: the account menu reads `state` and `isBusy`; Sign Out calls `account.signOut()` then `session.stopSyncing()` (in `AppModel.signOut()`).

- [ ] **Step 1: Write the failing adapter tests:**
  - `unauthorizedRetriesOnceWithARefreshedToken`: stub answers 401 then 200; two requests; the first carries `Bearer t1` (forceRefresh false), the second `Bearer t2` (forceRefresh true); the call succeeds; `tokenRejected` not called.
  - `secondUnauthorizedReportsTheRejectedToken`: 401 twice; throws `.notSignedIn`; `tokenRejected` called once; exactly two requests.
  - Existing `unauthorizedMapsToNotSignedIn` is updated to the two-request behaviour.
- [ ] **Step 2: Run** suite `GoogleSheetsGatewayTests`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement the adapter** retry in the single request path, so every gateway call gets it (it combines with the existing one-retry-after-400 in `batchUpdate`: a request is sent at most once more per cause).
- [ ] **Step 4: Implement `GoogleAccount`:**
  - `signingOutIfRevoked` signs out only for AppAuth OAuth-token errors `invalid_grant`, `invalid_client`, `unauthorized_client` (domain `org.openid.appauth.oauth_token`; take the codes from `OIDError.h` in `build/DerivedData/SourcePackages/checkouts/AppAuth-iOS`) or `GIDSignInError.hasNoAuthInKeychain`; every other unclassified error maps to `.temporarilyUnavailable` (retryable).
  - Sign Out during a restore: a counter bumped by `signOut()`; a restore adopts its user only if the counter did not change since it started.
  - `isBusy` around `signIn()` and `restoreSignIn()`.
  - Update `AppModel` to build the gateway with the two closures.
- [ ] **Step 5: Run the whole unit suite and a build.** Expected: all pass.
- [ ] **Step 6: Commit** — "Refresh the token once after a 401 and sign out only when Google says the sign-in is dead".

### Task 3: The look adapter, readable errors, and the app shell

**Files:**
- Create: `MobileApp/UI/Style/Glass.swift`, `MobileApp/UI/Common/UserMessage.swift`, `MobileApp/UI/Common/ErrorBanner.swift`, `MobileApp/UI/AppRouter.swift`, `MobileApp/UI/RootView.swift`, `MobileApp/App/UITestSeed.swift`
- Modify: `MobileApp/App/AppModel.swift`, `MobileApp/MobileAppApp.swift`, `MobileApp/App/SheetCheckView.swift` (shown from the account menu in Debug only; no behaviour change)
- Test: `MobileAppTests/UserMessageTests.swift`

**Interfaces:**
- `Glass.swift` (all `View` extensions):
  - `primaryActionStyle()` — 26+: `.buttonStyle(.glassProminent)`; below: `.buttonStyle(.borderedProminent)`. Both `.controlSize(.large)`, capsule.
  - `secondaryActionStyle()` — 26+: `.buttonStyle(.glass)`; below: `.buttonStyle(.bordered)`.
  - `floatingBar()` — 26+: `.glassEffect(.regular.interactive(), in: .capsule)`; below: `.background(.bar, in: .capsule)` with a 0.5 pt `.separator` stroke.
  - `struct FloatingControls<Content: View>: View` — 26+: `GlassEffectContainer(spacing: 12) { content }`; below: `HStack(spacing: 12) { content }`. Used for the bottom controls of Pair and the Defense editor.
- `struct UserMessage: Equatable { let text: LocalizedStringResource; let action: Action? ; enum Action { case signIn, openSpreadsheet } }` and `static func UserMessage.for(_ error: any Error) -> UserMessage`.
- `struct ErrorBanner: View` — shows a `UserMessage` with its action button, on the content layer (no glass).
- `@Observable final class AppRouter { var path: [Route] }`, `enum Route: Hashable { case subject(UUID), pair, students(UUID), works(UUID), questions(subjectID: UUID, workID: UUID) }`.
- `AppModel` additions: `func signOut()` (account sign-out + `session?.stopSyncing()`); launch runs `performHousekeepingIfDue(temporaryDirectory: .temporaryDirectory, cachesDirectory: .cachesDirectory)` once; `sceneWentToBackground()` wraps `store.flush()` in `UIApplication.shared.beginBackgroundTask` / `endBackgroundTask`; in Debug, launch argument `-UITestFakeGateway` builds the session on an `InMemorySubjectSpreadsheet` and an in-memory store seeded by `UITestSeed`.
- `UITestSeed.seed(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet) async throws` — one connected Subject "Web development" with Students "Ivanova Anna" (21-1, 21-1/1) and "Petrov Ivan" (21-1), Works "Lab 1", "Lab 2" (Lab), and one Prepared Question "What does a PHP session store?" on Lab 1. Launch argument `-UITestOffline` sets the fake offline after seeding.
- `RootView(model:)` — `NavigationStack(path:)` rooted at a placeholder Subjects list (Task 4 fills it); at launch with `session.pair != nil` the path is `[.subject(pair.subjectID), .pair]`.

- [ ] **Step 1: Write the failing `UserMessageTests`:** one test per mapping, asserting `text` (via `String(localized:)`) and `action`:
  - `.offline` → "You're offline. Changes will sync when you're back online." / nil
  - `.notSignedIn` → "Sign in to Google to sync." / `.signIn`
  - `.sheetNotFound("Journal")` → "The sheet “Journal” is missing. Rename it back in Google Sheets." / `.openSpreadsheet`
  - `.spreadsheetNotFound` → "The spreadsheet can't be found. It may have been deleted." / nil
  - `.permissionDenied` → "You don't have access to this spreadsheet." / nil
  - `.rateLimited`, `.temporarilyUnavailable` → "Google Sheets is busy. The app will try again shortly." / nil
  - `.rejected(_)`, `.indexOutOfRange` → "Google Sheets refused a change. Open the spreadsheet to check it." / `.openSpreadsheet`
  - `.summaryLayoutDamaged` → "The Summary sheet's layout was changed by hand. Restore it to sync." / `.openSpreadsheet`
  - `.unknownStudent`, `.unknownWork` → "A change refers to a Student or Work that's no longer in the spreadsheet." / `.openSpreadsheet`
  - `.secondIndividualWork` → "A Subject can have only one Individual Work." / nil
  - `.emptyName` → "Enter a name." ; `.duplicateSubjectName` → "A Subject with this name already exists." ; `.emptyQuestion` → "Enter the question." ; `.alreadyConnected` → "This Subject is already connected." ; `.notConnected` → "Connect the Subject to a spreadsheet first."
  - `GoogleAccountError.sheetsAccessNotGranted` → "Allow access to Google Sheets when you sign in." / `.signIn`
  - any other error → "Something went wrong. Try again." / nil
  - `everyTeacherSessionErrorHasAMessage`: every `TeacherSessionError` case maps to a message other than the generic one, except `noPair`, `invalidGrade`, `invalidScore`, `unknownQuestion`, `unknownDefense`, `unknownSubject`, `hasPendingChanges`, which the screens prevent or handle themselves.
- [ ] **Step 2: Run** suite `UserMessageTests`. Expected: FAIL (no type).
- [ ] **Step 3: Implement** the files above; `MobileAppApp` shows `RootView` instead of `SheetCheckView`.
- [ ] **Step 4: Run** the unit suite, a build and the glass linter. Expected: pass; linter clean. Launch in the simulator with `-UITestFakeGateway`: the placeholder root shows.
- [ ] **Step 5: Commit** — "Add the look adapter, readable error messages and the app shell".

### Task 4: Subjects and Subject screens, and the account menu

**Files:**
- Create: `MobileApp/UI/Subjects/SubjectsView.swift`, `MobileApp/UI/Subjects/AddSubjectSheet.swift`, `MobileApp/UI/Subjects/AccountMenu.swift`, `MobileApp/UI/Subject/SubjectView.swift`, `MobileApp/UI/Subject/ConnectExistingSheet.swift`
- Modify: `MobileApp/UI/RootView.swift`

**Interfaces:**
- Consumes: Task 1 `syncError(subjectID:)`, `pendingChangeCount(subjectID:)`; Task 2 `isBusy`; Task 3 `AppRouter`, `UserMessage`, `ErrorBanner`, `primaryActionStyle()`.
- Produces for Task 6: the Subject screen's **Start Pair** opens `PairSetupSheet(subjectID:)` (Task 6 creates it; until then the button is present and opens nothing).
- Produces for Task 5: List rows push `.students(id)` and `.works(id)`.

- [ ] **Step 1: Subjects** (`SubjectsView`): `List` of Subjects (name; "Not connected" or the pending count "2 changes not synced"); tap pushes `.subject(id)`; swipe has no delete (removal lives on the Subject screen). Empty state: `ContentUnavailableView("Add your first Subject", systemImage: "books.vertical", description: "A Subject is a course you teach, such as Web development.")` with an Add Subject button. Toolbar: `AccountMenu` (leading) and Add (trailing, `plus`). `AddSubjectSheet`: one text field, Create (disabled only while empty), errors shown inline with `UserMessage`.
- [ ] **Step 2: Account menu:** `Menu` with a person icon. Not configured: "Google sign-in isn't set up" (disabled). Signed out: "Sign In with Google". Signed in: the email (disabled) and "Sign Out" (calls `AppModel.signOut()`). While `isBusy`: a `ProgressView` instead of the icon. Debug only: "Google Sheets Check" opens `SheetCheckView` in a sheet.
- [ ] **Step 3: Subject** (`SubjectView`): title = Subject name. A top `ErrorBanner` for `syncError(subjectID:)` (action Sign In → `account.signIn()`, Open Spreadsheet → `openURL(spreadsheetURL)`). Sections:
  - **Spreadsheet.** Not connected: "Create New Spreadsheet" and "Use Existing Spreadsheet…" (opens `ConnectExistingSheet`: a field for a URL or ID; the ID is the path component after `/d/` when a URL is pasted; Connect). Both disabled and show a `ProgressView` while a connection is running. Connected: "Open in Google Sheets", the sheets used ("Sheets: Students, Works, … " or "Sheets prefixed “<prefix> - ”"), "Disconnect" (confirmation dialog).
  - **Lists.** "Students" (count) → `.students`, "Works" (count) → `.works`. Disabled while not connected.
  - **Remove from This iPhone** (destructive): confirmation dialog; with pending changes the dialog says "N changes haven't reached the spreadsheet and will be lost." and its destructive button passes `discardingPendingChanges: true`. The spreadsheet is never touched (say so in the dialog).
  - Bottom: **Start Pair** with `primaryActionStyle()`, inside `.safeAreaInset(edge: .bottom)`; disabled while not connected or the Subject has no Works.
  - `.refreshable { try? await session.syncSubject(id) }`.
- [ ] **Step 4: Build, lint, screenshot** Subjects (empty and with the seeded Subject) and Subject (connected) with `-UITestFakeGateway`. Expected: build passes, linter clean, screenshots saved.
- [ ] **Step 5: Commit** — "Add the Subjects and Subject screens and the account menu".

### Task 5: Students and Works screens

**Files:**
- Create: `MobileApp/UI/Lists/StudentsView.swift`, `MobileApp/UI/Lists/AddStudentSheet.swift`, `MobileApp/UI/Lists/ImportStudentsSheet.swift`, `MobileApp/UI/Lists/WorksView.swift`, `MobileApp/UI/Lists/AddWorkSheet.swift`, `MobileApp/UI/Lists/PreparedQuestionsView.swift`
- Modify: `MobileApp/UI/RootView.swift` (destinations)

**Interfaces:**
- Consumes: `students(subjectID:)`, `groups(subjectID:)`, `subgroups(subjectID:group:)`, `addStudent`, `importStudents`, `works(subjectID:)`, `addWork`, `preparedQuestions(subjectID:workID:)`, `addPreparedQuestion`, `removePreparedQuestion`; Task 3 `UserMessage`.

- [ ] **Step 1: Students:** sections per Group (blank Group shown last as "No Group"), rows sorted by surname with the Subgroup as secondary text; `.searchable` filters by `searchStudents`. Toolbar menu "Add Student" / "Import List". Add: Full Name, Group (text field with the existing Groups as suggestions, blank ones excluded), Subgroup (optional). Import: Group, Subgroup, a multi-line editor "One full name per line"; the result says "Added N Students" (skipped duplicates are not counted). A footer: "Edit or remove Students in the spreadsheet."
- [ ] **Step 2: Works:** Labs in sheet order, then the Individual Work in its own section. Add Work: name, kind picker Lab / Individual Work; `secondIndividualWork` shown inline as its `UserMessage`. Tap a Work → `PreparedQuestionsView`: list, add field at the top, swipe to delete (`removePreparedQuestion`).
- [ ] **Step 3: Build, lint, screenshot** Students, Import, Works, Prepared Questions with `-UITestFakeGateway`.
- [ ] **Step 4: Commit** — "Add the Students and Works screens".

### Task 6: Pair setup and the pair's Defense list

**Files:**
- Create: `MobileApp/UI/Pair/PairSetupSheet.swift`, `MobileApp/UI/Pair/PairView.swift`, `MobileApp/UI/Pair/DefenseRow.swift`
- Modify: `MobileApp/UI/Subject/SubjectView.swift` (Start Pair opens the sheet), `MobileApp/UI/RootView.swift`

**Interfaces:**
- Consumes: `startPair`, `endPair`, `pair`, `pairDefenses()`, `deleteDefense`, `pendingChangeCount`, `syncError`, `syncNow()`; Task 3 `FloatingControls`, `floatingBar()`, `primaryActionStyle()`, `secondaryActionStyle()`.
- Produces for Task 7: `PairView` presents `DefenseEditor(mode:)` where `enum DefenseEditorMode { case new(focusSearch: Bool), edit(DefenseRecord) }`.
- Adds to `DefenseRecord` (built in `record(of:in:)`, `TeacherSession+Defenses.swift`): `let recordedAt: Date` and `let value: String` — the Summary-cell text of that Defense from `DefenseRules.summaryValue(latest:)` (grade, or `answered/asked`, or the rounded score average). The row shows `value`; the rule is not re-implemented in the UI. A facade test in `RecordingDefenseTests`, `recordShowsItsSummaryValue`: a Defense with grade 8 has `value == "8"`, one with answered + half and no grade has `value == "1.5/2"`.

- [ ] **Step 1: Pair setup** (`.presentationDetents([.medium, .large])`): Group picker (non-blank Groups), Subgroup picker ("All" plus the chosen Group's Subgroups), Work picker (Labs then the Individual Work), **Start** (`primaryActionStyle()`). If a pair is running (any Subject), Start first shows a confirmation "End the pair for <Work> and start a new one?". After starting, the router path becomes `[.subject(id), .pair]`.
- [ ] **Step 2: Pair screen:** large title = Work name; subtitle text "Subject · Group · Subgroup" under it in the list header; `ErrorBanner` for the pair Subject's error. Rows (`DefenseRow`): initials circle (content layer, a solid accent-tinted fill), name, "Attempt N · HH:mm" from `recordedAt`, `value` right-aligned with `monospacedDigit()`. Write the `recordShowsItsSummaryValue` test first and see it fail before adding the two fields. Tap → editor in `.edit`. Swipe → Delete with confirmation. Empty state: "Record the first Defense".
- [ ] **Step 3: Toolbar:** trailing Sync button (`arrow.triangle.2.circlepath`) with `.badge(pendingChangeCount)` that runs `Task { try? await session.syncNow() }` and shows a `ProgressView` while it runs; a `Menu` (`ellipsis`) with "Open in Google Sheets" and "End Pair" (confirmation; ends the pair and pops to the Subject).
- [ ] **Step 4: Bottom controls:** `FloatingControls { search button (magnifyingglass, label "Find Student", .floatingBar()); "New Defense" (plus, primaryActionStyle()) }` in `.safeAreaInset(edge: .bottom)`; search opens the editor with `focusSearch: true`.
- [ ] **Step 5: Build, lint, screenshot** pair setup, Pair empty and Pair with two Defenses (record them through the facade in a Debug-only seed path or by hand), on iOS 27.
- [ ] **Step 6: Commit** — "Add pair setup and the pair's Defense list".

### Task 7: The Defense editor

**Files:**
- Create: `MobileApp/UI/Defense/DefenseDraft.swift`, `MobileApp/UI/Defense/DefenseEditor.swift`, `MobileApp/UI/Defense/StudentPicker.swift`, `MobileApp/UI/Defense/QuestionRow.swift`, `MobileApp/UI/Defense/QuestionBankSheet.swift`, `MobileApp/UI/Defense/GradePicker.swift`
- Test: `MobileAppTests/DefenseDraftTests.swift`

**Interfaces:**
- `struct DefenseDraft: Equatable` — `var studentID: UUID?`, `var questions: [DraftQuestion]`, `var grade: Int?`, `var note: String`; `struct DraftQuestion: Identifiable, Equatable { let id: UUID; var source: QuestionSource; var text: String; var result: AnswerResult? }`.
  - `var problems: [DraftProblem]` — `enum DraftProblem: Equatable { case noStudent, noQuestions, unmarked(count: Int) }`, in that order.
  - `var saveLabel: LocalizedStringResource` — "Save" when no problems, else "Choose a Student", "Add a question", "Mark 1 question" / "Mark N questions" for the first problem.
  - `func inputs() -> [AskedQuestionInput]?` — nil while any problem exists; otherwise the questions in order.
  - `init(editing record: DefenseRecord)` — every question `.typed(text)` with its result; `studentID` set.
- `DefenseEditor(mode: DefenseEditorMode)` — Save calls `recordDefense` / `updateDefense` with `draft.inputs()!`, then dismisses at once (the facade returns before the push, Task 1). Facade errors show as an `ErrorBanner` and keep the sheet open.

- [ ] **Step 1: Write the failing `DefenseDraftTests`:**
  - `emptyDraftNeedsAStudentFirst`: `problems == [.noStudent, .noQuestions]`, `inputs() == nil`, save label "Choose a Student".
  - `unmarkedQuestionBlocksSaving`: student set, two questions, one marked `.answered`, one `nil` → `problems == [.unmarked(count: 1)]`, label "Mark 1 question", `inputs() == nil`.
  - `markedDraftGivesInputsInOrder`: two questions `.prepared(id)` `.half` and `.typed("Why?")` `.score(7)` → `inputs()` equals those two `AskedQuestionInput`s in order.
  - `gradeAndNoteAreOptional`: marked questions, no grade, empty note → no problems.
  - `editingKeepsResults`: `init(editing:)` from a record with `[("A", .answered), ("B", .notAnswered)]` → no problems, results kept.
- [ ] **Step 2: Run** suite `DefenseDraftTests`. Expected: FAIL.
- [ ] **Step 3: Implement `DefenseDraft`; run the suite.** Expected: PASS.
- [ ] **Step 4: Build the editor** (sheet, `.presentationDetents([.large])`, `NavigationStack` inside):
  - Toolbar: leading Close (`xmark`, label "Cancel"), trailing Save (`checkmark`, label = `saveLabel`, `primaryActionStyle()` look via the toolbar's prominent placement on 26+: use `ToolbarItem(placement: .confirmationAction)`); tapping Save with problems shows the problem text under the title instead of saving.
  - **Student** section: `StudentPicker` — a search field focused on `.new(focusSearch: true)`, results from `searchStudents` with the pair's Group/Subgroup; after picking, name, Group/Subgroup and `previousDefenses` ("Attempt 1 · 2026-09-15 · 1.5/3"). Fixed (not changeable) in `.edit`.
  - **Questions** section: `QuestionRow` per question — text, then a segmented `Picker` with no selection when `result == nil` (Answered / Half / No / 1–10); choosing 1–10 shows a `Picker` 1…10 (wheel or menu) and stores `.score(n)`. Swipe removes it from the draft.
  - **Defense Grade** section: `GradePicker` — "None" plus ten 44-pt circular buttons 1…10 in a wrapping row; the chosen one filled with the accent colour.
  - **Note** section: `TextField(axis: .vertical)` with the prompt "Each line becomes a bullet".
  - `.edit`: a destructive "Delete Defense" button at the end (confirmation), calling `deleteDefense` and dismissing.
  - Bottom: `FloatingControls { "+ Question" with the Work's prepared count, `.floatingBar()` }` opening `QuestionBankSheet`: search over `preparedQuestions`, tap to add `.prepared(id)`, swipe to remove from the bank (`removePreparedQuestion`, confirmation), and a field "Type a new question" adding `.typed(text)`.
- [ ] **Step 5: Build, lint, screenshot** the editor empty, filled (two questions, one 1–10 score, grade 7), and the question bank.
- [ ] **Step 6: Commit** — "Add the Defense editor with unmarked questions that block saving".

### Task 8: UI smoke tests, strings, docs and the carry-over map

**Files:**
- Modify: `MobileAppUITests/MobileAppUITests.swift` (replaced), `MobileApp/Localizable.xcstrings`, `docs/manual-checks/google-sheets.md`, `docs/superpowers/plans/plan-3-carry-over.md`
- Create: `docs/superpowers/plans/plan-4-carry-over.md`

**Interfaces:**
- Consumes: the launch arguments `-UITestFakeGateway` and `-UITestOffline` (Task 3); accessibility identifiers the UI tests need, added in the screens if missing: `subjectRow`, `startPair`, `pairStart`, `newDefense`, `studentSearch`, `saveDefense`, `defenseRow`, `syncButton`.

- [ ] **Step 1: Replace the UI test** with three tests, each launching with `-UITestFakeGateway`:
  - `testLaunchShowsSubjects`: the "Web development" row exists.
  - `testSetUpAPair`: open the Subject, Start Pair, pick Group 21-1 and Lab 1, Start; the navigation bar shows "Lab 1". Then go back, Start Pair again with Lab 2: the confirmation appears; confirm; "Lab 2" shows.
  - `testRecordOneDefense` (also with `-UITestOffline`): from a started pair, New Defense, type "Ivan", pick "Petrov Ivan", add the prepared question, mark Answered, Save; the editor is gone, one `defenseRow` shows "Petrov Ivan", and the Sync button's badge reads 1 or more.
- [ ] **Step 2: Run** `-only-testing:MobileAppUITests`. Expected: three pass.
- [ ] **Step 3: Fill `Localizable.xcstrings`.** Run `xcodebuild -exportLocalizations -project MobileApp.xcodeproj -localizationPath build/Localizations -exportLanguage en` (the project already sets `SWIFT_EMIT_LOC_STRINGS = YES` and prefers String Catalogs), which brings the catalog up to date with the screens' strings. Check that the catalog now holds the screens' keys (for example "New Defense", "Start Pair") and none is marked stale; if the command leaves it empty, say so in the report instead of filling it by hand.
- [ ] **Step 4: Docs.** Add a "Screens" section to `docs/manual-checks/google-sheets.md` with steps S1–S6: sign in from the account menu; create and connect a Subject; start a pair; record a Defense offline and see it sync; break a sheet name and see the Subject's banner; run the same on an iOS 18 simulator or phone and check the classic look (no glass, filled Start Pair / New Defense, all controls present). Update the manual check's intro: the check screen is now under the account menu in Debug builds.
- [ ] **Step 5: Carry-over map.** In `plan-3-carry-over.md`, mark each item "Done in Plan 3 (Task N)" or "Moved to Plan 4". Create `plan-4-carry-over.md` holding every moved item, grouped as in the design doc's *Carry-over* section.
- [ ] **Step 6: Run the whole unit suite, the UI tests and the linter.** Expected: all pass, linter clean.
- [ ] **Step 7: Commit** — "Add the UI smoke tests, fill the String Catalog, and record what moves to Plan 4".
