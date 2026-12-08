# Google Sheets Adapter and Sign-In Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Connect the app to the teacher's real Google account. Sign in with Google, then read and write a real Subject Spreadsheet through the Sheets API v4 in the same requests the in-memory fake already counts. Retry failed syncs with the spec's backoff.

**Architecture:**
- **The adapter.** `GoogleSheetsGateway` is a second adapter at the existing `SubjectSpreadsheetGateway` seam. It turns each gateway call into exactly one HTTPS request through an injectable `HTTPTransport`, so its request translation is tested against a stub transport and never touches the network in tests.
- **Sign-in.** `GoogleAccount` wraps Google Sign-In for iOS and hands the adapter a fresh access token for every request.
- **Core changes.** The core gains batched reads, sheets created in the same request as the spreadsheet, the multi-Subject guard, a more faithful fake, and a retry loop with backoff.
- **The check screen.** A temporary check screen replaces the template `ContentView`, so the teacher can sign in, run a check against a scratch spreadsheet and look at the result. Plan 3 builds the real screens.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing. Foundation, Synchronization (`Mutex`), Network (`NWPathMonitor`), and GoogleSignIn-iOS (Swift Package).

**Spec:** `docs/specs/0001-defense-recording.md`, vocabulary in `GLOSSARY.md`, rationale in `docs/adr/0001-google-sheet-is-the-master-copy.md`. This plan also turns every item of `docs/superpowers/plans/plan-2-carry-over.md` into a task or a ruling (see "Carry-over map" below). Conventions follow `docs/superpowers/plans/2026-12-08-sheet-modules-batched-writes.md`.

## Global Constraints

- **Platform:** iOS 18.0 minimum, Swift 6, app target default isolation `MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`. The test target is not MainActor by default, so every suite is `@MainActor`.
- **Dependencies:** Foundation, Synchronization, Network, SwiftUI, and the `GoogleSignIn` product of `https://github.com/google/GoogleSignIn-iOS`. Nothing else.
- **Swift Testing:** `import Testing`, `@testable import MobileApp`.
- **Two seams, no others:**
  - Core tests drive only `TeacherSession` and `InMemorySubjectSpreadsheet`. They assert facade results, the fake's cells and the fake's request logs (`reads`, `writeBatches`).
  - Adapter tests drive only `GoogleSheetsGateway` with a `StubTransport` and assert the HTTP requests it sends and the values it returns.
  - No test touches the network or `GoogleAccount`.
- **The 126 existing tests stay green.** Their only allowed edits are:
  - the renames that Task 1's protocol reshape forces;
  - the tightened request guards in Task 1;
  - the fake's grid growth in Task 2, where a test writes past a grid it set up itself;
  - the UI test in Task 7.
- **One gateway call is one HTTP request.** The only exception: `batchUpdate` sends one metadata request first when a sheet it names is missing from the adapter's sheet map, and re-sends once after a 400 (Task 5).
- **Text is text.** Every `.text` value is written as `userEnteredValue.stringValue`. The adapter never uses `USER_ENTERED` or `RAW` value input: that path parses "21-1", "1/3" or a UUID into dates or numbers.
- **No adapter work on the main actor.** Every type under `MobileApp/Google/` except `GoogleAccount` is `nonisolated`. The adapter's async methods are `@concurrent`, and its mutable state lives in a `Mutex`.
- **HTTP responses are never cached on disk.** The production transport uses `URLSessionConfiguration.ephemeral` with `urlCache = nil`.
- **Backoff:** the first retry comes 5 s after a failed sync, the delay doubles, it is capped at 300 s, and retries run in the foreground only (spec, *Energy and network*).
- **Project file:** synchronized folders, so files are created, deleted and renamed on disk with git. `project.pbxproj` is edited only in Task 6, and only for the items listed there.
- **Commits:** messages have no `Co-Authored-By` or other Claude attribution lines.
- **English UI.** User-facing strings are SwiftUI string literals that land in `MobileApp/Localizable.xcstrings`, which Task 7 creates.
- **Test command** (from the worktree root):

  `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests -quiet`

  - One suite: `-only-testing:MobileAppTests/<Suite>`.
  - One test: `-only-testing:MobileAppTests/<Suite>/<test>()`. The trailing `()` is required.
  - Task 6 also needs `xcodebuild build … -destination 'platform=iOS Simulator,name=iPhone 17'`.

## Review Focus

1. **A Group "21-1", a Subgroup "1/3" or an ID reaches the sheet as text,** not as a date or a number. Covered by the Task 5 test `textThatLooksLikeADateIsWrittenAsAString`.
2. **A Subject name with an apostrophe or spaces** ("Teacher's C++ 2") becomes a sheet prefix that must be quoted in A1 ranges. Covered by the Task 4 test `rangesQuoteTitlesWithApostrophes`.
3. **The teacher renamed or deleted an app sheet.** The sync fails with `sheetNotFound`, nothing is retried in a loop, and the changes stay pending. Covered by the Task 4 test `readOfMissingSheetThrowsSheetNotFound` and the Task 3 test `permanentFailureIsNotRetried`.
4. **The Google sign-in expired or was revoked mid-sync.** The sync stops with `notSignedIn`, nothing is lost and nothing retries until the teacher signs in again. Covered by the Task 3 test `permanentFailureIsNotRetried` (parameterised over `.notSignedIn`) and the Task 4 test `unauthorizedMapsToNotSignedIn`.
5. **A whole semester is decoded** (a Summary of about 17k cells, a Journal ID column of about 15k cells) without freezing the screen. Covered by the Task 4 test `requestsAreSentOffTheMainThread`.

## Rulings made while writing this plan

1. **The gateway protocol is reshaped once, in Task 1:**
   - `createSpreadsheet(title:sheets:)` creates the five sheets in the same request, so a new spreadsheet has no empty "Sheet1" and costs one request.
   - `addSheets(_:in:)` adds the missing sheets in one request.
   - `info(of:)` returns the spreadsheet title together with its sheet titles; the multi-Subject guard needs the title.
   - `readRows(sheets:in:)` and `readColumn(_:sheets:in:)` read several sheets in one request.
   - The single-sheet `readRows`, `readColumn`, `addSheet` and `sheetTitles` are removed (replace, don't layer).
2. **App-created sheets have an exact grid:** as many rows as header rows and as many columns as the widest header row. Every new row and column is therefore inserted, which the core already does ("insert before write"). The spreadsheet stays tidy, and the "insert at the grid edge" path runs on every new row, so the manual check exercises it.
3. **Reading through `spreadsheets.get` with a field mask, not `values:batchGet`.**
   - Each read response also carries every read sheet's `sheetId` and grid size, so the adapter's title→sheetId map is refreshed for free.
   - Push reads every sheet it writes in the same run, just before its batch. A renamed or re-created sheet is therefore caught before a write, never written by a stale ID.
   - Cost: the grid-data JSON is larger than the values JSON. It is decoded off the main actor.
4. **Insert translation.**
   - `insert` at an index below the sheet's current count is `insertDimension` with `inheritFromBefore = index > 0`. At an index equal to the count it is `appendDimension`.
   - Either way it is followed by an `updateDimensionProperties` that sets `hiddenByUser: false`, and a `repeatCell` that clears `userEnteredFormat` on the new row or column.
   - So a new row or column never carries a teacher's colour or a hidden state (spec story 53). The white background of refreshed Summary cells comes after, from `writeCell`.
5. **A batch rejected with 400 is retried once.** The adapter drops its sheet map, fetches fresh metadata and re-sends once if every title still resolves. A second 400 throws `.rejected(message)`. This is safe because a batch is atomic.
6. **The core's "unbuildable operation" path stays as it is** (carry-over: recovery path). It cannot be reached:
   - `checkStillListed` refuses to record, edit or delete a Defense whose Student or Work is gone;
   - only a pull removes Students or Works;
   - a pull runs only with an empty outbox.

   If it is ever reached, the operation stays pending, and Plan 3 shows it as blocked. Cost if wrong: one Subject stuck until the app is reinstalled.
7. **The retry loop lives in `TeacherSession`,** with an injected `sleep`, so the "one seam" tests can drive it. Retryable failures are `.offline`, `.rateLimited` and `.temporarilyUnavailable`; every other error stops the loop and is shown as `lastSyncError`.
8. **The app's bundle ID becomes `com.devrdn.studentchecker`,** with display name "Student Checker"; the project and target names stay `MobileApp`. The Google iOS OAuth client is registered with this bundle ID. The teacher may pick another before Task 6 runs.
9. **The Google client ID is not committed.**
   - It lives in a git-ignored `Config/Google.local.xcconfig`, which the committed `Config/Google.xcconfig` includes optionally (`#include?`).
   - Without it the app builds and runs, and the check screen shows "Google sign-in is not configured".
10. **Flushing the working copy when the app goes to the background** is pulled forward from Plan 3 into Task 7: the app now holds real data. It is one call in the scene-phase handler Task 7 adds anyway.

## Carry-over map

Every item from `plan-2-carry-over.md`:

| Carry-over item | Where |
|---|---|
| Multi-Subject guard | Task 1 |
| Recovery path for an operation that can't be built | Ruling 6 (unreachable) |
| Spec wording of the gateway sketch | Task 1 |
| Sheet ID cache, request-count test | Task 4 (map from reads), Task 5 (`batchUpdate` use, request counts) |
| `.move` as the final position | Task 5 |
| Insert at the grid edge | Task 5 (ruling 4) |
| Formatting inherited on insert | Task 5 (ruling 4) |
| Text values as `stringValue` | Task 5 |
| `valueRenderOption=FORMULA` and `isAppLabTotalFormula` normalisation | Task 4 (formula reads via `userEnteredValue.formulaValue`), manual check M6 |
| Formula reference rewriting | Task 2 (fake rewrites column references) |
| Grid bounds in the fake | Task 2 |
| Batched reads | Task 1 (protocol), Task 4 (adapter) |
| Decoding off the main actor | Task 4 |
| Quoting sheet titles | Task 4 |
| Error mapping | Task 4; backoff in Task 3 |
| Ephemeral URL session | Task 4 |
| Lab Total shape check is broad; explicit Lab cells | Plan 3: the shape check must also accept the formulas Sheets rewrites after column changes, so narrowing it needs the real-API evidence from M6 |
| Cache `appRows` and refill work | Plan 3 (responsiveness) |
| Pull-side failed-layout test | Task 1 |
| Compare IDs as UUIDs | Task 4 (decoding goes through the core's `UUID(sheetCell:)`; no adapter ID logic) |
| Plan 3 list | Plan 3, except the background flush (ruling 10) |

---

### Task 1: Reshape the gateway protocol, batch the reads, guard shared spreadsheets

**Files:**
- Modify: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift`
- Modify: `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift`
- Modify: `MobileApp/Core/Gateway/SheetLayout.swift` (a `newSheet(title:)` per kind)
- Modify: `MobileApp/Core/Session/TeacherSession.swift` (connect, `ensureSheets`)
- Modify: `MobileApp/Core/Sync/Pull.swift`
- Modify: `MobileApp/Core/Sync/Push.swift`
- Modify: `docs/specs/0001-defense-recording.md` (gateway sketch at line 107, testing note at line 155)
- Test: `MobileAppTests/ConnectingSubjectTests.swift`, `MobileAppTests/DeviceFootprintTests.swift`, `MobileAppTests/PullingListsTests.swift`

**Interfaces:**
- Produces (in `SubjectSpreadsheetGateway.swift`):

```swift
/// A sheet to create: its title, its rows of text, and which rows and columns are hidden.
nonisolated struct NewSheet: Equatable, Sendable {
    var title: String
    var rows: [[String]]
    var hiddenRows: Set<Int>
    var hiddenColumns: Set<Int>
}

nonisolated struct SpreadsheetInfo: Equatable, Sendable {
    var title: String
    var sheetTitles: [String]
}

protocol SubjectSpreadsheetGateway: AnyObject {
    /// One request: the spreadsheet with exactly `sheets`, each with a grid of exactly its rows and widest row.
    func createSpreadsheet(title: String, sheets: [NewSheet]) async throws -> SpreadsheetID
    func url(of spreadsheet: SpreadsheetID) -> URL
    func info(of spreadsheet: SpreadsheetID) async throws -> SpreadsheetInfo
    /// One request, all or none; grids sized as in `createSpreadsheet`. An empty list makes no request.
    func addSheets(_ sheets: [NewSheet], in spreadsheet: SpreadsheetID) async throws
    /// One request. Displayed text per sheet, in the order of `sheets`; trailing empty cells and rows trimmed.
    /// A formula shows its result (the fake, which does not evaluate, shows "").
    func readRows(sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[[String]]]
    /// One request; every cell's content, a formula as its formula.
    func readContents(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[CellContent]]
    /// One request. Displayed text of `column` from row 0 per sheet, in the order of `sheets`; trailing empty cells trimmed.
    func readColumn(_ column: Int, sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[String]]
    /// Unchanged.
    func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws
}
```

- Fake request log: a batched read appends ONE entry to `reads`, the titles joined with `", "` in request order (e.g. `"Students, Works, Questions"`). `info(of:)` logs `""`, as `sheetTitles` did.
- `SheetKind.newSheet(prefix: String?) -> NewSheet`, built from `headerRows`, `hiddenRows` and `hiddenColumns`.

- [ ] **Step 1: Write the failing tests**

In `ConnectingSubjectTests`:

```swift
@Test func secondSubjectConnectingToAnotherSubjectsSpreadsheetGetsPrefixedSheets() async throws {
    // A connects to a new spreadsheet (titled "Algorithms", unprefixed sheets).
    // B ("Databases") connects "as existing" to the same spreadsheet.
    #expect(world.sheet.sheetTitles(of: spreadsheet).contains("Databases Students"))
    // A's unprefixed Students rows are untouched and B's lists are empty.
}

@Test func connectingToAnAppSpreadsheetWhoseTitleIsTheSubjectsNameReusesItsSheets() async throws {
    // A connects to a new spreadsheet, then A is removed from the phone (no pending changes);
    // a new Subject with the same name connects "as existing" to it → no prefixed sheets are added,
    // and its lists are pulled from the unprefixed sheets.
}

@Test func newSpreadsheetIsCreatedWithItsFiveSheetsInOneRequest() async throws {
    // connectToNewSpreadsheet → writeBatchCount == 1 before the first pull's writes, and
    // sheetTitles(of:) == ["Students", "Works", "Questions", "Journal", "Summary"].
}
```

In `PullingListsTests`:

```swift
@Test func pullReadsTheThreeListsInOneRequest() async throws {
    // After a pull: world.sheet.reads contains "Students, Works, Questions" exactly once,
    // and contains no single "Students" entry.
}

@Test func failedSummaryLayoutOnPullLeavesTheListsAsTheyWere() async throws {
    // The teacher adds a Work row in the sheet; failNextBatchBeforeApplying; syncNow throws;
    // session.works(...) still lacks it; after a second syncNow it is there and the Summary has its column.
}
```

- [ ] **Step 2: Run them; expected FAIL** (compile errors on the new protocol, then the assertions).

Run: `… -only-testing:MobileAppTests/ConnectingSubjectTests -only-testing:MobileAppTests/PullingListsTests`

- [ ] **Step 3: Reshape the protocol and the fake** as in Interfaces.
  - The fake's `createSpreadsheet` and `addSheets` each count one write batch and create the sheets in one step.
  - `readRows(sheets:)` and `readColumn(_:sheets:)` throw `sheetNotFound(title)` for the first missing title.

- [ ] **Step 4: Move the core to the new calls.**
  - `connectToNewSpreadsheet` passes `SheetKind.allCases.map { $0.newSheet(prefix: nil) }`.
  - `ensureSheets` reads `info(of:)` once and calls `addSheets` once with the missing sheets.
  - Pull reads Students, Works and Questions with one `readRows(sheets:)`.
  - Push reads every needed ID column with one `readColumn(0, sheets:)`, in `SheetKind.allCases` order.

- [ ] **Step 5: Multi-Subject guard in `connectToExistingSpreadsheet`.** The unprefixed sheets are used only when all three hold:
  - the five unprefixed titles exist;
  - `info.title` equals the Subject's name (`caseInsensitiveCompare`);
  - no other Subject on the phone has `SpreadsheetConnection(spreadsheetID: id, sheetPrefix: nil)`.

  Otherwise the sheets are prefixed with the Subject's name.

- [ ] **Step 6: Tighten the request guards** in `DeviceFootprintTests` to the counts the batched reads now give.
  - Each bound must equal the observed count and be no higher than today's bound (first pull of 500 Students: 4 reads; one Defense: 2; 30 offline Defenses: 6).
  - Put the new numbers in the report.

- [ ] **Step 7: Update the spec.**
  - Line 107: replace the gateway sketch with the eight operations of the new protocol, one phrase each.
  - Line 155: replace the first sentence with: "Not unit-tested against Google: the real Sheets API and sign-in are checked by hand against a scratch spreadsheet; the adapter's request translation is tested against a stub transport."

- [ ] **Step 8: Run the whole suite; expected PASS**, with 126 + 5 tests and no warnings.

- [ ] **Step 9: Commit** with the message "Create sheets with the spreadsheet, read lists and ID columns in one request, keep another Subject's sheets apart".

---

### Task 2: A fake with grid bounds and formula references that follow column changes

**Files:**
- Modify: `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift`
- Test: `MobileAppTests/InMemorySpreadsheetTests.swift`, `MobileAppTests/SummaryLayoutTests.swift`

**Interfaces:**
- Consumes: Task 1's `NewSheet` and fake.
- Produces:
  - `FakeSheet` has `rowCount` and `columnCount`. Sheets from `createSpreadsheet` and `addSheets` get exactly `rows.count` × the widest row (at least 1 × 1).
  - `addTeacherSheet` gives 1000 × 26, Google's default.
  - `teacherAppendRow`, `teacherSetRow` and `teacherSetCell` grow the grid to fit, as the teacher adding rows in Sheets does.
  - `insert`, `delete` and `move` change the counts.
  - `writeRow` or `writeCell` outside the grid throws `GatewayError.indexOutOfRange`.

- [ ] **Step 1: Write the failing tests**

In `InMemorySpreadsheetTests`:

```swift
@Test func writingBelowTheGridIsRejectedUntilARowIsInserted() async throws {
    // A sheet created with one header row: batchUpdate([.writeRow([.text("x")], row: 1, sheet:)])
    // throws GatewayError.indexOutOfRange; [.insert(.rows, at: 1, sheet:), .writeRow(..., row: 1, ...)] succeeds.
}

@Test func insertingAColumnShiftsFormulaReferencesAtOrAfterIt() async throws {
    // Cell E3 holds .formula("=IFERROR(AVERAGE(C3:D3),\"\")"); insert column at 3 (D) →
    // the formula (now in F3) reads "=IFERROR(AVERAGE(C3:E3),\"\")".
    // Insert column at 5 (F, after the range's end) → the formula, now in G3, is still "=IFERROR(AVERAGE(C3:E3),\"\")".
}

@Test func deletingAColumnShiftsReferencesAfterItBack() async throws {
    // "=IFERROR(AVERAGE(C3:E3),\"\")" in F3; delete column 3 (D) → "=IFERROR(AVERAGE(C3:D3),\"\")" in E3.
}
```

In `SummaryLayoutTests`:

```swift
@Test func labTotalCoversANewLabAfterSheetsRewritesTheOldFormula() async throws {
    // Labs L1, L2 with Summary rows; add Lab L3 (goes before Lab Total) and sync →
    // every app row's Lab Total is exactly the app's formula over L1, L2, L3.
    // Must FAIL when the `mayBeStale` rule in SummarySheet.layOutChanges is disabled (say so in the report).
}
```

- [ ] **Step 2: Run them; expected FAIL.**

- [ ] **Step 3: Add the grid bounds.**

- [ ] **Step 4: Add the formula reference rewriting.** It applies to `.formula` cells of the same sheet, and only to A1 references written with letters and digits (`C3`, `C3:E3`, `$C$3`), which is all the app writes.
  - **Column insert at `c`:** every column reference at or after `c` gains 1.
  - **Column delete at `c`:** references after `c` lose 1. A reference to `c` itself becomes `#REF!`.
  - **Column move:** treated as a delete at `from` followed by an insert at `to`. This approximates Sheets, and the core only moves rows today.
  - **Rows:** row inserts and deletes rewrite row numbers the same way.

- [ ] **Step 5: Run the whole suite; expected PASS.** Where an existing test now fails only because it wrote past a grid it built itself, grow the grid in that test's setup and list the change in the report. Any other failure is a core bug: report it and stop.

- [ ] **Step 6: Commit** with the message "Give the fake Google's grid bounds and formula references that follow inserted and deleted columns".

---

### Task 3: Retry a failed sync with backoff, in the foreground only

**Files:**
- Modify: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift` (`GatewayError`)
- Modify: `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (`failNextRequest(with:)`)
- Create: `MobileApp/Core/Session/TeacherSession+AutoSync.swift`
- Modify: `MobileApp/Core/Session/TeacherSession.swift` (init parameter, stored state)
- Modify: `MobileApp/Core/Sync/Push.swift` (`commitAndPush` starts retrying after its push fails)
- Test: create `MobileAppTests/SyncRetryTests.swift`; extend `MobileAppTests/Support/TestWorld.swift` with `ManualSleeper`

**Interfaces:**
- Produces:

```swift
enum GatewayError: Error, Equatable {
    case offline
    case spreadsheetNotFound
    case sheetNotFound(String)
    case indexOutOfRange
    case notSignedIn
    case permissionDenied
    case rateLimited
    case temporarilyUnavailable
    /// Google refused the request as malformed; the message is Google's.
    case rejected(String)

    /// Worth trying again later without the teacher doing anything.
    var isRetryable: Bool  // true for .offline, .rateLimited, .temporarilyUnavailable
}

extension TeacherSession {
    /// Syncs every Subject now; after a retryable failure keeps retrying after 5, 10, 20 … 300 s while in the foreground.
    func requestSync()
    func appBecameActive()        // isInForeground = true, then requestSync()
    func appWentToBackground()    // isInForeground = false, cancels a waiting retry
    func networkBecameAvailable() // resets the delay to 5 s, then requestSync()
    /// The failure that stopped the last sync, or nil after a sync that succeeded.
    var lastSyncError: (any Error)? { get }
}
```

- `TeacherSession.init` gains `sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }` as its last parameter. Existing call sites keep compiling.
- The fake's `failNextRequest(with error: GatewayError)` makes the next gateway call of any kind throw `error` without applying anything, then resets.
- `ManualSleeper` (test support) records every requested `Duration` in `requested: [Duration]`, suspends the caller until `resume()`, and throws `CancellationError` if the task is cancelled while it waits.
- Exactly one sync loop runs at a time. `requestSync()` while one is running marks "again" so the loop syncs once more after its current attempt; it never starts a second loop.

- [ ] **Step 1: Write the failing tests** in `SyncRetryTests` (`@MainActor @Suite`).

```swift
@Test func offlineSaveRetriesAfterFiveSecondsThenBacksOffToFiveMinutes() async throws {
    // fake offline; recordDefense → pending 1.
    // Resume the sleeper repeatedly while still offline: requested == [5, 10, 20, 40, 80, 160, 300, 300] seconds.
}

@Test func retryPushesOnceBackOnline() async throws {
    // offline; recordDefense; fake online; sleeper.resume() → Journal has 1 row, pendingChangeCount == 0,
    // lastSyncError == nil, and no further sleep is requested.
}

@Test func backgroundCancelsTheWaitingRetryAndForegroundSyncsAtOnce() async throws {
    // offline; recordDefense; appWentToBackground() → the sleeper's wait is cancelled and no gateway call follows;
    // fake online; appBecameActive() → Journal has 1 row without any sleeper.resume().
}

@Test func networkComingBackSyncsAtOnceAndResetsTheDelay() async throws {
    // offline; record; resume twice (requested 5, 10); online; networkBecameAvailable() → pushed;
    // offline; record another → the next requested delay is 5 s.
}

@Test(arguments: [GatewayError.notSignedIn, .permissionDenied, .spreadsheetNotFound, .sheetNotFound("Journal")])
func permanentFailureIsNotRetried(error: GatewayError) async throws {
    // failNextRequest(with: error); requestSync() → no sleep requested, lastSyncError as? GatewayError == error,
    // the changes stay pending.
}

@Test func rateLimitIsRetried() async throws {
    // failNextRequest(with: .rateLimited) during a push → a 5 s sleep is requested; resume → pushed.
}
```

- [ ] **Step 2: Run the suite; expected FAIL.**

- [ ] **Step 3: Implement** `GatewayError.isRetryable`, `failNextRequest(with:)` and the loop in `TeacherSession+AutoSync.swift`.
  - **The loop:** `syncNow()`, then sleep while the failure is retryable and the app is in the foreground. The delay starts at 5 s, doubles, and is capped at 300 s.
  - **Error kinds:** a `TeacherSessionError` such as `summaryLayoutDamaged` is permanent.
  - **Push failures:** `commitAndPush` calls `startRetrying()` when its push throws a retryable error. That starts the loop with a sleep first, since the push has just failed.
  - **Cancellation:** a cancelled sleep ends the loop quietly.

- [ ] **Step 4: Run the whole suite; expected PASS** with no warnings.

- [ ] **Step 5: Commit** with the message "Retry failed syncs after 5 s doubling to 5 min while the app is in the foreground".

---

### Task 4: The Google adapter: transport, reads, sheet map and errors

**Files:**
- Create: `MobileApp/Google/HTTPTransport.swift`
- Create: `MobileApp/Google/GoogleSheetsGateway.swift`
- Create: `MobileApp/Google/SheetsJSON.swift` (Decodable response types; Encodable request types arrive in Task 5)
- Create: `MobileApp/Google/A1.swift`
- Test: create `MobileAppTests/GoogleSheetsGatewayTests.swift` and `MobileAppTests/Support/StubTransport.swift`

**Interfaces:**
- Consumes: Task 1's protocol and Task 3's `GatewayError`.
- Produces:

```swift
nonisolated protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSessionConfiguration.ephemeral`, `urlCache = nil`, `requestCachePolicy = .reloadIgnoringLocalCacheData`,
/// `timeoutIntervalForRequest = 30`.
nonisolated final class URLSessionTransport: HTTPTransport { init() }

nonisolated final class GoogleSheetsGateway: SubjectSpreadsheetGateway, Sendable {
    init(transport: any HTTPTransport, accessToken: @escaping @Sendable () async throws -> String)
}

nonisolated enum A1 {
    /// "Students" → "'Students'", "Teacher's C++" → "'Teacher''s C++'"
    static func quoted(_ title: String) -> String
    /// 0 → "A", 25 → "Z", 26 → "AA"
    static func column(_ index: Int) -> String
}
```

- `StubTransport` (test support) records every `URLRequest` in `requests`. It answers from a FIFO queue of `(status: Int, json: String)`, or throws a queued `URLError`. It also records whether each `send` ran on the main thread (`pthread_main_np() != 0`) in `ranOnMainThread: [Bool]`.

**Requests.**
- Base URL `https://sheets.googleapis.com/v4/spreadsheets`.
- Every request carries `Authorization: Bearer <token>`, from the closure, called once per request.
- `url(of:)` returns `https://docs.google.com/spreadsheets/d/<id>/edit`.

| Call | Request |
|---|---|
| `info(of:)` | `GET /<id>?fields=properties.title,sheets.properties(sheetId,title,gridProperties(rowCount,columnCount))` |
| `readRows(sheets:)` | `GET /<id>?ranges=<quoted title>`, once per sheet, `&fields=sheets(properties(sheetId,title,gridProperties(rowCount,columnCount)),data(rowData(values(formattedValue))))` |
| `readColumn(c, sheets:)` | the same with ranges `<quoted title>!<col>:<col>` |
| `readContents(sheet:)` | one range, with `values(userEnteredValue)` in place of `values(formattedValue)` |

- `userEnteredValue` decoding: `stringValue` → `.text`, `numberValue` → `.number`, `formulaValue` → `.formula`, `boolValue` → `.text("TRUE"/"FALSE")`, absent → `.empty`.
- Rows and cells are trimmed as the protocol says, and every query value is percent-encoded.
- Every read response refreshes the sheet map: title → (sheetId, rowCount, columnCount), per spreadsheet, held in a `Mutex`.

**Error mapping:**

| Condition | `GatewayError` |
|---|---|
| `URLError` `.notConnectedToInternet`, `.networkConnectionLost`, `.timedOut`, `.cannotFindHost`, `.cannotConnectToHost`, `.dnsLookupFailed`, `.dataNotAllowed`, `.internationalRoamingOff` | `.offline` |
| Any other `URLError` | `.temporarilyUnavailable` |
| 401 | `.notSignedIn` |
| 403 with `error.status == "PERMISSION_DENIED"` | `.permissionDenied` |
| 429, or 403 with `"RESOURCE_EXHAUSTED"` | `.rateLimited` |
| 404 | `.spreadsheetNotFound` |
| 5xx | `.temporarilyUnavailable` |
| 400 on a read | One `info(of:)` request follows. The first requested title that is missing gives `.sheetNotFound(title)`; otherwise `.rejected(error.message)`. |
| Other 400 | `.rejected(error.message)` |

- [ ] **Step 1: Write the failing tests** in `GoogleSheetsGatewayTests`. Each one queues the JSON Google would send and asserts the request and the result.

```swift
@Test func readRowsAsksForAllSheetsInOneRequestAndTrims() async throws
// 1 request; GET; path "/v4/spreadsheets/S1"; query has ranges='Students' and ranges='Works'
// and the formattedValue field mask; result [[["ID","Full Name"],["a","Ann"]], [["ID"]]] from a response
// with a trailing empty row and trailing empty cells.

@Test func readColumnUsesAColumnRange() async throws
// readColumn(0, sheets: ["Journal"]) → ranges='Journal'!A:A; readColumn(27, ...) → AB:AB.

@Test func readContentsKeepsFormulasAndTypes() async throws
// userEnteredValue {formulaValue:"=IFERROR(AVERAGE(D3:E3),\"\")"} → .formula(same text); {numberValue: 7} → .number(7);
// {stringValue:"21-1"} → .text("21-1"); {} → .empty.

@Test func rangesQuoteTitlesWithApostrophes() async throws
// A1.quoted("Teacher's C++ 2 Students") == "'Teacher''s C++ 2 Students'" and the request's decoded query carries it.

@Test func infoReturnsTitleAndSheetTitles() async throws

@Test func everyRequestCarriesAFreshBearerToken() async throws
// token closure returns "t1" then "t2" → two requests with "Bearer t1" and "Bearer t2".

@Test func readOfMissingSheetThrowsSheetNotFound() async throws
// 400 {"error":{"code":400,"message":"Unable to parse range: 'Journal'","status":"INVALID_ARGUMENT"}},
// then info without "Journal" → throws .sheetNotFound("Journal"); 2 requests.

@Test func unauthorizedMapsToNotSignedIn() async throws

@Test(arguments: [(429, GatewayError.rateLimited), (403, .permissionDenied), (404, .spreadsheetNotFound), (503, .temporarilyUnavailable)])
func httpErrorsMapToGatewayErrors(status: Int, expected: GatewayError) async throws
// 403 body status "PERMISSION_DENIED".

@Test func noNetworkMapsToOffline() async throws   // queued URLError(.notConnectedToInternet)

@Test func requestsAreSentOffTheMainThread() async throws
// called from this @MainActor test: transport.ranOnMainThread == [false].

@Test func productionTransportCachesNothing()
// URLSessionTransport's session configuration: urlCache == nil, requestCachePolicy == .reloadIgnoringLocalCacheData.
// Expose the configuration as an internal `let configuration: URLSessionConfiguration` for this test.
```

- [ ] **Step 2: Run the suite; expected FAIL.**

- [ ] **Step 3: Implement** the files listed above. `batchUpdate`, `createSpreadsheet` and `addSheets` throw `GatewayError.rejected("not implemented")` until Task 5.

- [ ] **Step 4: Run the whole suite; expected PASS** with no warnings.

- [ ] **Step 5: Commit** with the message "Read Subject Spreadsheets through the Sheets API with one request per read".

---

### Task 5: The Google adapter: creating sheets and batch writes

**Files:**
- Modify: `MobileApp/Google/GoogleSheetsGateway.swift`, `MobileApp/Google/SheetsJSON.swift` (Encodable request types)
- Test: `MobileAppTests/GoogleSheetsGatewayTests.swift`

**Interfaces:**
- Consumes: Task 4's transport, sheet map, error mapping and `A1`.

**Requests.**

- **`createSpreadsheet(title:sheets:)`** sends `POST /v4/spreadsheets` with `{properties:{title}, sheets:[…]}`. Each sheet is:

  ```
  {properties:{title, gridProperties:{rowCount, columnCount}},
   data:[{startRow:0, startColumn:0,
          rowData:[{values:[{userEnteredValue:{stringValue}}]}],
          rowMetadata:[{hiddenByUser:Bool}], columnMetadata:[{hiddenByUser:Bool}]}]}
  ```

  - The grid is exactly the rows × the widest row, at least 1 × 1.
  - Empty strings send `{}` in place of a `userEnteredValue`.
  - The response's `spreadsheetId` and `sheets[].properties` seed the sheet map.

- **`addSheets(_:in:)`** sends one `POST /<id>:batchUpdate` with, per sheet in order:
  - `addSheet{properties:{sheetId, title, gridProperties}}`, where the `sheetId` is a random positive `Int32` not in the map;
  - one `updateCells{start:{sheetId,rowIndex:0,columnIndex:0}, rows, fields:"userEnteredValue"}`;
  - one `updateDimensionProperties{range:{sheetId,dimension,startIndex,endIndex:startIndex+1}, properties:{hiddenByUser:true}, fields:"hiddenByUser"}` per hidden row or column.

- **`batchUpdate(_:in:)`** sends one `POST /<id>:batchUpdate` `{requests:[…]}`, built in order from the changes.
  - **Sheet IDs:** each sheet is resolved through the map. A title missing from the map triggers one `info`-style metadata request first. A title missing even then throws `.sheetNotFound(title)` before anything is sent.
  - **Grid counts:** the adapter tracks each sheet's row and column count through the batch (+1 per insert, −1 per delete).

  | Change | Requests |
  |---|---|
  | `.insert(d, at: i)` with `i < count` | `insertDimension{range:{sheetId, dimension:"ROWS"/"COLUMNS", startIndex:i, endIndex:i+1}, inheritFromBefore: i > 0}` |
  | `.insert(d, at: i)` with `i == count` | `appendDimension{sheetId, dimension, length:1}` |
  | both inserts, followed by | `updateDimensionProperties{range:[i,i+1), properties:{hiddenByUser:false}, fields:"hiddenByUser"}` and `repeatCell{range:<row i or column i>, cell:{}, fields:"userEnteredFormat"}` |
  | `.delete(d, at: i)` | `deleteDimension{range:[i,i+1)}` |
  | `.move(d, from: f, to: t)` | `moveDimension{source:[f,f+1), destinationIndex: t > f ? t + 1 : t}` |
  | `.writeRow(cells, row: r)` | `updateCells{start:{sheetId,rowIndex:r,columnIndex:0}, rows:[{values:cells}], fields:"userEnteredValue"}` |
  | `.writeCell(c, note:, whiteBackground:, row:, column:)` | `updateCells` of one cell. `fields` is `"userEnteredValue"`, plus `"note"` unless the note is `.keep`, plus `"userEnteredFormat.backgroundColor"` when `whiteBackground`. `.set(s)` sends `note:s`; `.clear` sends no `note` but lists the field; white is `{red:1,green:1,blue:1}`. |

  - **Cell values:** `.text` → `{stringValue}`, `.number` → `{numberValue}`, `.formula` → `{formulaValue}`, `.empty` → no `userEnteredValue` (the field mask clears it).
  - **A 400 is retried once.** Drop the spreadsheet's map, send one metadata request, re-resolve every title, and re-send the same batch. A second 400 throws `.rejected(message)`. A title that is gone throws `.sheetNotFound`.

- [ ] **Step 1: Write the failing tests.** Parse each request body with `JSONSerialization` and assert keys and values.

```swift
@Test func createSpreadsheetSendsTheFiveSheetsWithExactGridsAndHiddenIDs() async throws
// one POST; sheets[4] (Summary) gridProperties {rowCount:2, columnCount:4}; rowMetadata[0].hiddenByUser == true;
// Journal columnMetadata[0] and [2] hidden; returns SpreadsheetID("new-id"); a following batchUpdate on "Journal"
// makes no metadata request (map seeded).

@Test func addSheetsIsOneBatchWithChosenSheetIDs() async throws
// addSheet.properties.sheetId == the sheetId used by the following updateCells and updateDimensionProperties.

@Test func insertInsideTheGridInheritsFromBeforeAndResetsFormat() async throws
// map says Students has 3 rows; .insert(.rows, at: 2) → insertDimension inheritFromBefore true, then
// updateDimensionProperties hiddenByUser false, then repeatCell fields "userEnteredFormat" over row 2.

@Test func insertAtRowZeroDoesNotInheritFromBefore() async throws

@Test func insertAtTheGridEdgeAppends() async throws
// rows: count 3, insert at 3 → appendDimension{dimension:"ROWS", length:1}; a second insert at 4 in the same batch
// also appends (count tracked); columns: count 4, insert at 4 → appendDimension COLUMNS.

@Test func moveDownConvertsToSheetsDestinationIndex() async throws
// .move(.rows, from: 2, to: 5) → destinationIndex 6; .move(.rows, from: 5, to: 2) → destinationIndex 2.

@Test func textThatLooksLikeADateIsWrittenAsAString() async throws
// .writeRow([.text("21-1"), .text("1/3"), .id(uuid), .number(7), .formula("=A1"), .empty], ...) →
// values[0].userEnteredValue == ["stringValue": "21-1"], [1] stringValue "1/3", [2] stringValue uuid.uuidString,
// [3] numberValue 7, [4] formulaValue "=A1", [5] has no userEnteredValue; fields == "userEnteredValue".

@Test func writeCellFieldsFollowNoteAndBackground() async throws
// (.keep,false) → "userEnteredValue"; (.set("n"),true) → "userEnteredValue,note,userEnteredFormat.backgroundColor"
// with note "n" and backgroundColor {1,1,1}; (.clear,false) → "userEnteredValue,note" with no note key.

@Test func coldMapCostsOneMetadataRequestThenNone() async throws
// fresh gateway; batchUpdate on "Journal" twice → requests: GET metadata, POST, POST (3 in all).

@Test func eachGatewayCallIsOneRequestWhenTheMapIsWarm() async throws
// after a readColumn of Journal and Summary: readContents, readRows(3 sheets), readColumn(2 sheets),
// batchUpdate(touching Journal and Summary) → exactly 4 more requests.

@Test func batchRejectedOnceIsResentWithFreshSheetIDs() async throws
// 400 "No grid with id: 7" then metadata (Journal now id 9) then 200 → 3 requests; the re-sent body uses sheetId 9.

@Test func batchNamingAMissingSheetSendsNothing() async throws
// metadata without "Summary" → throws .sheetNotFound("Summary"); no POST.
```

- [ ] **Step 2: Run the suite; expected FAIL.**

- [ ] **Step 3: Implement** the Encodable request types and the three methods.

- [ ] **Step 4: Run the whole suite; expected PASS** with no warnings.

- [ ] **Step 5: Commit** with the message "Write Subject Spreadsheets through one Sheets batchUpdate per gateway call".

---

### Task 6: Google Sign-In and project configuration

**Files:**
- Modify: `MobileApp.xcodeproj/project.pbxproj`. Only these edits:
  - add a package reference to `https://github.com/google/GoogleSignIn-iOS` (`upToNextMajorVersion` from the newest release tag, found with `git ls-remote --tags https://github.com/google/GoogleSignIn-iOS`);
  - add the `GoogleSignIn` product to the MobileApp target (package product dependency and Frameworks build phase);
  - set `INFOPLIST_FILE = Config/Info.plist` and the `baseConfigurationReference` to `Config/Google.xcconfig` for the app target's Debug and Release;
  - set `PRODUCT_BUNDLE_IDENTIFIER` to `com.devrdn.studentchecker` (tests: `com.devrdn.studentchecker.tests` and `com.devrdn.studentchecker.uitests`);
  - set `INFOPLIST_KEY_CFBundleDisplayName = "Student Checker"`.
- Create: `Config/Google.xcconfig`, `Config/Google.local.xcconfig.example`, `Config/Info.plist`, `MobileApp/Google/GoogleAccount.swift`, `docs/setup/google-cloud.md`
- Modify: `.gitignore` (add `Config/Google.local.xcconfig`)

**Interfaces:**
- `Config/Google.xcconfig`:

```
GOOGLE_CLIENT_ID =
GOOGLE_REVERSED_CLIENT_ID = none.invalid
#include? "Google.local.xcconfig"
```

- `Config/Google.local.xcconfig.example` shows the two settings with placeholder values: `XXXX.apps.googleusercontent.com` and `com.googleusercontent.apps.XXXX`.
- `Config/Info.plist` holds only:
  - `GIDClientID` = `$(GOOGLE_CLIENT_ID)`;
  - `CFBundleURLTypes`: one entry with `CFBundleURLSchemes` = [`$(GOOGLE_REVERSED_CLIENT_ID)`].

  `GENERATE_INFOPLIST_FILE` stays `YES`, so Xcode merges the generated keys into it. `Config/` sits outside the synchronized `MobileApp/` folder, so it is not copied as a resource.
- `GoogleAccount` (MainActor, `@Observable`):

```swift
@Observable final class GoogleAccount {
    enum State: Equatable { case notConfigured, signedOut, signedIn(email: String) }
    static let sheetsScope = "https://www.googleapis.com/auth/spreadsheets"
    private(set) var state: State
    /// `clientID` from Bundle.main's "GIDClientID"; empty or missing → .notConfigured and every other call is a no-op.
    init(clientID: String?)
    /// Restores a previous sign-in (no UI).
    func restore() async
    /// Presents Google's sign-in from the key window's root view controller with `sheetsScope`.
    /// Throws GoogleAccountError.sheetsAccessNotGranted (and signs out) when the teacher unticks Sheets access.
    func signIn() async throws
    func signOut()
    /// A valid access token, refreshed if needed (`refreshTokensIfNeeded`); throws GatewayError.notSignedIn when signed out.
    func accessToken() async throws -> String
    /// Forwards a URL opened by the app to Google Sign-In.
    func handle(_ url: URL) -> Bool
}

enum GoogleAccountError: Error { case sheetsAccessNotGranted }
```

- `docs/setup/google-cloud.md`: the teacher's walkthrough. It covers:
  - creating a project in Google Cloud;
  - enabling the Google Sheets API;
  - setting up the OAuth consent screen: External, Testing, app name "Student Checker", the teacher's email as a test user, and the `…/auth/spreadsheets` scope;
  - creating an OAuth client of type iOS with bundle ID `com.devrdn.studentchecker`;
  - copying `Config/Google.local.xcconfig.example` to `Config/Google.local.xcconfig` and filling the client ID and the reversed client ID ("iOS URL scheme") from the client's page;
  - a note that in Testing mode Google expires a refresh token after 7 days, so the teacher signs in again weekly.

- [ ] **Step 1: Make the project edits and create the config files.**
  - Run `xcodebuild -resolvePackageDependencies -project MobileApp.xcodeproj -scheme MobileApp`; expected: GoogleSignIn and its dependencies resolve.

- [ ] **Step 2: Implement `GoogleAccount`.** It uses `GIDSignIn.sharedInstance`: `configuration`, `restorePreviousSignIn()`, `signIn(withPresenting:hint:additionalScopes:)`, `currentUser`, `refreshTokensIfNeeded()`, `signOut()` and `handle(_:)`. Check `grantedScopes` for `sheetsScope` after sign-in.

- [ ] **Step 3: Build; expected `BUILD SUCCEEDED` with no warnings from project files.**

  ```
  xcodebuild build -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -quiet
  ```

  Then check the built app's `Info.plist` with `plutil -p build/DerivedData/Build/Products/Debug-iphonesimulator/MobileApp.app/Info.plist`. It must show:
  - `CFBundleIdentifier` = `com.devrdn.studentchecker`;
  - `GIDClientID` = `""`;
  - `CFBundleURLTypes`;
  - `CFBundleDisplayName` = `Student Checker`.

- [ ] **Step 4: Run the whole suite; expected PASS.** `GoogleAccount` has no tests (spec: sign-in is checked by hand).

- [ ] **Step 5: Commit** with the message "Add Google Sign-In with a git-ignored client ID and rename the bundle to Student Checker".

---

### Task 7: Wire the app and add the Google Sheets check screen

**Files:**
- Create: `MobileApp/App/AppModel.swift`, `MobileApp/App/NetworkWatcher.swift`, `MobileApp/App/SheetCheckView.swift`, `MobileApp/Localizable.xcstrings`, `docs/manual-checks/google-sheets.md`
- Modify: `MobileApp/MobileAppApp.swift`, `MobileAppUITests/MobileAppUITests.swift`
- Delete: `MobileApp/ContentView.swift` (`git rm`)

**Interfaces:**
- Consumes:
  - `GoogleAccount` (Task 6);
  - `GoogleSheetsGateway` and `URLSessionTransport` (Tasks 4–5);
  - `TeacherSession.appBecameActive()`, `appWentToBackground()`, `networkBecameAvailable()`, `requestSync()`, `lastSyncError` (Task 3);
  - `FileWorkingCopyStore(url:)` and `flush()`;
  - the facade's list and Defense methods.
- `AppModel` (MainActor, `@Observable`) owns:
  - `account`;
  - `session`, built with `GoogleSheetsGateway(transport: URLSessionTransport(), accessToken: { try await account.accessToken() })` and `FileWorkingCopyStore(url:)` at `Application Support/WorkingCopy.json`, with the directory created if missing;
  - `network: NetworkWatcher`.

  If `TeacherSession.init` throws (an undecodable file), show the error on the check screen. Never overwrite the file.
- `NetworkWatcher` wraps `NWPathMonitor` on its own queue. It calls `onAvailable` on the main actor when the path goes from unsatisfied to satisfied.
- `MobileAppApp`:
  - shows `SheetCheckView`;
  - sends `.onOpenURL` to `account.handle`;
  - on `scenePhase`:
    - `.active` → `await account.restore()` (first time only), then `session.appBecameActive()`;
    - `.background` → `session.appWentToBackground()`, then `try? await store.flush()`.
  - When `ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil` (unit tests hosted in the app), it builds nothing and shows an empty view.

**`SheetCheckView`.** A `NavigationStack` with the title "Google Sheets Check" (accessibility identifier `sheetCheckTitle`) and a `Form` of these sections:
1. **Account:**
   - "Google sign-in is not configured" with a pointer to `docs/setup/google-cloud.md`;
   - or "Sign In with Google";
   - or "Signed in as <email>" with "Sign Out".
2. **Check** (enabled when signed in):
   - **"Run Check":**
     - creates a Subject named `Sheet Check <yyyy-MM-dd HH-mm>` and calls `connectToNewSpreadsheet`;
     - adds Students "Ivanova Anna" (Group `21-1`, Subgroup `1/3`) and "Petrov Ivan" (Group `21-1`, no Subgroup);
     - adds Works "Lab 1" and "Lab 2" (Lab) and "Course Project" (Individual);
     - starts a pair (`21-1`, Lab 1);
     - records a Defense for Ivanova with a typed question "What is a B-tree?" answered and a typed question "Explain hashing" half, no grade, and the note "Good\nNeeds practice";
     - records a Defense for Petrov with grade 8;
     - calls `syncNow()`.
   - **"Add Student":** adds "Aaronson Bob" (Group `21-1`).
   - **"Add Lab":** adds a Lab named "Lab <n+1>".
   - **"Record Defense for Ivanova":** a retake with grade 6.
   - **"Sync Now".**
3. **Status:**
   - the Subject name;
   - "Pending changes: <n>";
   - `lastSyncError` or the last action's error, as text;
   - "Open Spreadsheet" (a `Link` to `spreadsheetURL`).

Every action is disabled while one is running. Errors show as text, never as a crash.

**`docs/manual-checks/google-sheets.md`.** The by-hand check against a scratch spreadsheet. Each step names what the teacher does and what they should see:
- **M1:** sign in; the consent screen asks for Sheets access; the screen shows the email.
- **M2:** Run Check. The new spreadsheet has exactly Students, Works, Questions, Journal and Summary, and no "Sheet1". Column A is hidden in every sheet, column C too in the Journal, and row 1 in the Summary.
- **M3:** `21-1` and `1/3` show as typed, left-aligned (text), not as dates.
- **M4:** Summary values:
  - Ivanova on Lab 1 shows `1.5/2`; Petrov on Lab 1 shows `8`; both cells are white;
  - Ivanova's note has one block with "Questions:" and "Comments:" bullets;
  - the Lab Total is a formula.
- **M5:** colour Petrov's Summary row red by hand, then Add Student. Aaronson's new row (sorted first) is not red, and Petrov's row is still red.
- **M6:** Add Lab. A "Lab 3" column appears before Lab Total, and every Lab Total formula is now `=IFERROR(AVERAGE(<Lab 1>:<Lab 3>),"")`.
  - Write down the formula text the sheet shows; it is the evidence for the Lab Total item deferred to Plan 3.
  - Type a number over one Lab Total, Add Lab again, and check that the typed number stays.
- **M7:** move Ivanova's Summary row to the bottom by hand, then Sync Now. The rows are back in surname order.
- **M8:** turn the Mac's Wi-Fi off, then Record Defense. "Pending changes" is 2 or more. Turn Wi-Fi on: within about 5–10 s pending drops to 0 and the Journal has the retake as Attempt 2.
- **M9:** rename the Journal sheet by hand, then Sync Now. The error reads as a missing sheet and pending stays. Rename it back and Sync Now: pending is 0.
- **M10:** Sign Out, then Sync Now. The error says the teacher is not signed in.

- [ ] **Step 1: Update the UI test** to `testCheckScreenIsShown`: launch the app and expect `app.navigationBars.staticTexts["Google Sheets Check"]` or the `sheetCheckTitle` element within 5 s. Run it; expected FAIL.

  `xcodebuild test … -only-testing:MobileAppUITests`

- [ ] **Step 2: Implement** the files listed above and delete `ContentView.swift`.

- [ ] **Step 3: Run the UI test and the whole unit suite; expected PASS.** Then build, launch in the simulator and take a screenshot of the check screen. With no client ID configured it shows "Google sign-in is not configured". Attach the screenshot path to the report.

- [ ] **Step 4: Commit** with the message "Wire the app to Google and add a Google Sheets check screen for checking by hand".

---

## Self-review notes

**Spec coverage:**
- Story 1 (sign-in): Tasks 6 and 7.
- Stories 3–7 (connect and open spreadsheet): Task 1 (one-request creation, guard) and Task 7 (the "Open Spreadsheet" link).
- Stories 41 and 44 (automatic sync, no duplicates): Task 3 retry. The duplicates guard comes from the existing idempotent outbox and is checked by hand in M8.
- Stories 52–53 (white, never other colours): Task 5 (insert resets format; white only via `writeCell`) and M5.
- Story 58 and *Energy and network* (quiet background sync, backoff, foreground only, no polling): Task 3, Task 4 (off-main), and `NetworkWatcher` in Task 7.
- *Storage* (ephemeral session): Task 4.
- The spec's "Google Sign-In for iOS, scope for Google Sheets read/write" and the OAuth client in test-user mode: Task 6 and its setup document.

**Type consistency:**
- `NewSheet`, `SpreadsheetInfo`, `readRows(sheets:in:)`, `readColumn(_:sheets:in:)` and `addSheets(_:in:)` are defined in Task 1 and used in Tasks 4, 5 and 7.
- The `GatewayError` cases are defined in Task 3 and mapped in Task 4.
- The `accessToken` closure is defined in Task 4 and supplied in Task 7.
