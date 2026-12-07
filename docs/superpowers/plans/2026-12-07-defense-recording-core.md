# Defense Recording Core Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the app's core — domain rules, working copy, outbox/sync and the `TeacherSession` facade — against an in-memory Subject Spreadsheet, so every teacher scenario in the spec's Testing Decisions passes as a unit test.

**Architecture:** `TeacherSession` (the facade, `@Observable`, MainActor) owns a Codable `WorkingCopy` persisted through a `WorkingCopyStore`. Every change to the spreadsheet goes through an outbox of idempotent operations keyed by row IDs; push runs the outbox against a `SubjectSpreadsheetGateway`, pull reads Students/Works/Questions and reconciles the Summary layout. Tests use `InMemorySubjectSpreadsheet`, which models cells (content, note, background, other formatting) and row/column insert/delete/move like Google Sheets.

**Tech Stack:** Swift 6, SwiftUI app target with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, Swift Testing, Foundation only.

**Spec:** `docs/specs/0001-defense-recording.md` (vocabulary: `GLOSSARY.md`; rationale: `docs/adr/0001-google-sheet-is-the-master-copy.md`)

**This is plan 1 of 3.** Plan 2: real Google Sheets v4 gateway + Google Sign-In. Plan 3: SwiftUI screens, String Catalog, XCUITest smoke tests against the in-memory gateway, Xcode project rename to Student Checker. Neither is in this plan. Triggers that need the app running (push when the network comes back, pull on app start and on entering a Subject) are wired in Plan 3; this plan provides `syncNow()`, `pull(subjectID:)` and push-after-save.

## Global Constraints

- iOS 18.0 minimum, Swift 6, app target default isolation `MainActor`. The test target is NOT MainActor by default: mark every test suite `@MainActor`.
- Foundation and Swift standard library only; no third-party dependencies in this plan.
- Unit tests use Swift Testing (`import Testing`, `@testable import MobileApp`), like `MobileAppTests/MobileAppTests.swift`.
- **One seam:** tests drive only `TeacherSession` and the `InMemorySubjectSpreadsheet` (as the teacher's spreadsheet). They assert only facade return values and fake-spreadsheet state. No test touches `WorkingCopy`, the outbox, `SyncEngine` code or domain helpers directly, and no test depends on call order of gateway methods.
- All service text written to the spreadsheet (sheet names, headers, note labels) is English, exactly as given in this plan.
- Dates come from the injected clock (`now`) and are written as `YYYY-MM-DD` in the injected `timeZone`.
- Every Student, Work, Prepared Question and Defense has a stable `UUID`, written to the spreadsheet as `uuid.uuidString` in a hidden column.
- Defense Grade and question score are integers 1–10.
- The app never colours cells, except setting a Summary Work cell's background to white when a Defense saved, edited or deleted changes it (and not when no Defense remains). It never changes any other formatting.
- New source files go under `MobileApp/Core/…`, test files under `MobileAppTests/…`; the project uses synchronized folders, so no `project.pbxproj` edits are needed.
- Commit messages have no `Co-Authored-By` or other Claude attribution lines.
- Test command (from the repo root; replace `<Suite>` or drop the suffix to run all unit tests):
  `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests/<Suite> -quiet`

## Decisions beyond the spec (rulings)

The spec leaves these open; the plan fixes them so tasks agree.

1. **Summary carries IDs.** Summary column A is a hidden Student ID column and row 1 is a hidden row of Work IDs (A1 = `ID`, Lab Total's marker = `LAB_TOTAL`). Visible headers are row 2. Student rows start at row 3. Without this, renaming a Student or Work in the spreadsheet would break the Summary (spec scenario "renaming and moving a Student").
2. **App block vs. foreign cells in the Summary.** App columns start at column D and run until the first blank marker in row 1; app rows start at row 3 and run until the first row with blank column A. Columns/rows after the block belong to the teacher and are never touched.
3. **Layout changes move cells.** Summary rows/columns are inserted, deleted and moved (never rewritten) so the teacher's colours and Final Grades travel with their cells.
4. **Lab Total formula** is `=IFERROR(AVERAGE(<first lab><r>:<last lab><r>),"")`, or `=IFERROR(AVERAGE(""),"")` with no Labs. "The app's formula" = any formula starting `=IFERROR(AVERAGE(` and ending `),"")`; the app rewrites it when the Lab columns change, and writes Lab Total only into a newly inserted row or over its own formula.
5. **Summary cell types.** A grade or average is written as a number; `x/y` is written as text (so Google never turns `2/3` into a date). List rows are written as text.
6. **Without a Defense Grade**, the note's grade line and the Journal's Answered column show the Summary rule-2/3 value: all statuses → `Answered: 1.5/3` / `1.5/3`; any score → `Average: 8` / `8`. A Defense with no questions and no grade shows `0/0`.
7. **Note block separator** is a line of ten hyphens: blocks are joined with `"\n----------\n"`.
8. **Shared-spreadsheet prefix:** sheet title = `"<Subject name> - <Sheet>"`, e.g. `Web development - Students`. A new spreadsheet the app creates has unprefixed sheets and is titled with the Subject name.
9. **Sync = push, then pull.** Pull of a Subject runs only when its outbox is empty after the push, so pull never drops items added on the phone. After each list change or Defense change the facade attempts a push and swallows its failure (changes stay pending); `syncNow()` rethrows it.
10. **Pushes are serialized** and work on the live working copy: an operation is removed from the outbox only after it succeeds, and nothing written during a push is lost (no copy-and-write-back of the whole state).
11. **List edits need a connected Subject** (`TeacherSessionError.notConnected` otherwise); connecting does `ensure sheets → pull`. The spreadsheet is the master copy for lists. The Journal is never pulled; Defenses live on the phone that recorded them (spec says pull reads "lists").
12. **Hand-added rows:** a row whose ID cell is blank, not a UUID, or a duplicate of an earlier row's ID gets a new ID written back. In Questions, the Work ID cell may hold a Work's name (case-insensitive); pull resolves it and writes the ID back; questions for unknown Works are ignored. Work Kind `individual` (any case) → Individual, anything else → Lab; a second Individual row in the sheet is ignored.
13. **Names** are trimmed with inner whitespace collapsed. Surname = first word. Sorting uses `localizedCaseInsensitiveCompare` on surname, then full name, then ID. Groups/subgroups sort with `localizedStandardCompare`. Import skips blank lines and names already present in the same Group+Subgroup (case-insensitive).
14. **Search:** every whitespace-separated query token must be found (case- and diacritic-insensitive) inside some word of the full name; empty query returns everyone. Result order: the selected Subgroup (or Group if no Subgroup) first, then the rest of the Subject; each part sorted by surname.
15. **Typed question → Prepared Question** unless the Work already has one with the same trimmed text (case-insensitive).
16. **Attempt order:** by `recordedAt`, ties broken by recording order. The pair's Defense list = Defenses of the pair's Work recorded at or after `startPair`.
17. **Average rounding:** `.toNearestOrAwayFromZero` (7.5 → 8).

## Review Focus

1. A Summary value like `2/3` or a Group like `21-1` must stay text in the sheet, never a date or number → Task 7 asserts `.text("2.5/3")` / `.number(7)`; Task 4 asserts list rows are `.text`.
2. The teacher's own work in the Summary (a Final Grade typed over a cell, custom colours, extra columns/rows after the app's block) must survive pulls and unrelated pushes → Tasks 6 and 7 have tests for it.
3. A Students row copy-pasted together with its hidden ID must become a second Student, not merge with the first → Task 2 test `duplicateIDGetsNewID`.
4. Messy input — extra spaces, blank lines and the same name pasted twice in an import, a question typed that already exists → normalized and not duplicated (Tasks 2, 4, 5).
5. Two Defenses recorded back to back while the first push is still running must both reach the Journal and both stay on the phone → Task 8 test `concurrentRecordsBothSurvive`.

---

### Task 1: Gateway, in-memory spreadsheet, working copy, Subjects and connecting

**Files:**
- Create: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift` (protocol + `SpreadsheetID`, `CellContent`, `NoteUpdate`, `Dimension`, `GatewayError`)
- Create: `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (the fake; lives in the app target because Plan 3's UI smoke tests launch against it)
- Create: `MobileApp/Core/Gateway/SheetLayout.swift` (`SheetKind`, titles, header rows, hidden rows/columns)
- Create: `MobileApp/Core/Domain/Models.swift` (all value types below)
- Create: `MobileApp/Core/WorkingCopy/WorkingCopy.swift`, `MobileApp/Core/WorkingCopy/WorkingCopyStore.swift`
- Create: `MobileApp/Core/Session/TeacherSession.swift`
- Create: `MobileAppTests/Support/TestWorld.swift`
- Test: `MobileAppTests/ConnectingSubjectTests.swift`

**Interfaces:**
- Produces (gateway; all rows/columns 0-based):
  ```swift
  struct SpreadsheetID: Hashable, Codable, Sendable { var rawValue: String }
  enum CellContent: Equatable, Codable, Sendable { case empty, text(String), number(Double), formula(String) }
  enum NoteUpdate: Equatable, Sendable { case keep, set(String), clear }
  enum Dimension: Sendable { case rows, columns }
  enum GatewayError: Error, Equatable { case offline, spreadsheetNotFound, sheetNotFound(String), indexOutOfRange }
  protocol SubjectSpreadsheetGateway: AnyObject {
      func createSpreadsheet(title: String) async throws -> SpreadsheetID
      func url(of spreadsheet: SpreadsheetID) -> URL
      func sheetTitles(in spreadsheet: SpreadsheetID) async throws -> [String]
      func addSheet(title: String, rows: [[String]], hiddenRows: Set<Int>, hiddenColumns: Set<Int>, in spreadsheet: SpreadsheetID) async throws
      /// Displayed text of every row; trailing empty cells and trailing empty rows trimmed. Formula cells read as "".
      func readRows(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[String]]
      func appendRow(_ values: [CellContent], sheet: String, in spreadsheet: SpreadsheetID) async throws
      /// Overwrites cells 0..<values.count of `row`; notes, backgrounds and other cells untouched.
      func updateRow(_ values: [CellContent], at row: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
      func insert(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
      func delete(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
      /// Array semantics: remove at `from`, insert at `to` (final position). Cells move with all their formatting.
      func move(_ dimension: Dimension, from: Int, to: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
      func readCell(row: Int, column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws -> CellContent
      func writeCell(_ content: CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
  }
  ```
- Produces (fake, for tests acting as the teacher):
  ```swift
  enum CellBackground: Equatable { case none, white, custom(String) }
  struct FakeCell: Equatable { var content: CellContent = .empty; var note: String?; var background: CellBackground = .none; var otherFormatting: String? }
  final class InMemorySubjectSpreadsheet: SubjectSpreadsheetGateway {
      var isOffline: Bool                       // every gateway call throws .offline
      var failNextWriteAfterApplying: Bool      // next mutating call applies, then throws .offline, then resets
      private(set) var writeCount: Int          // mutating gateway calls that applied
      func makeSpreadsheet(title: String) -> SpreadsheetID               // teacher's existing spreadsheet
      func addTeacherSheet(_ title: String, rows: [[String]], in: SpreadsheetID)
      func sheetTitles(of: SpreadsheetID) -> [String]
      func rows(_ sheet: String, in: SpreadsheetID) -> [[String]]        // same text as readRows, ignores isOffline
      func cell(_ sheet: String, _ a1: String, in: SpreadsheetID) -> FakeCell
      func isRowHidden(_ row: Int, sheet: String, in: SpreadsheetID) -> Bool
      func isColumnHidden(_ column: Int, sheet: String, in: SpreadsheetID) -> Bool
      func teacherAppendRow(_ values: [String], sheet: String, in: SpreadsheetID)
      func teacherSetRow(_ values: [String], at row: Int, sheet: String, in: SpreadsheetID)
      func teacherDeleteRow(at row: Int, sheet: String, in: SpreadsheetID)
      func teacherMoveRow(from: Int, to: Int, sheet: String, in: SpreadsheetID)
      func teacherSetCell(_ content: CellContent, _ a1: String, sheet: String, in: SpreadsheetID)
      func teacherSetBackground(_ background: CellBackground, _ a1: String, sheet: String, in: SpreadsheetID)
      func teacherSetOtherFormatting(_ formatting: String?, _ a1: String, sheet: String, in: SpreadsheetID)
  }
  ```
  Every gateway method begins with `await Task.yield()` (so concurrent callers interleave like a network), then checks `isOffline`. `url(of:)` returns `https://docs.google.com/spreadsheets/d/<rawValue>`. Teacher helpers never count toward `writeCount`. A number reads as text without a trailing `.0` (`7` → `"7"`, `7.5` → `"7.5"`).
- Produces (domain values, all `Codable`, `Equatable`):
  ```swift
  struct Subject: Identifiable { let id: UUID; var name: String; var connection: SpreadsheetConnection? }
  struct SpreadsheetConnection { var spreadsheetID: SpreadsheetID; var sheetPrefix: String?; func title(of kind: SheetKind) -> String }
  struct Student: Identifiable { let id: UUID; var fullName: String; var group: String; var subgroup: String? }
  enum WorkKind: String { case lab = "Lab", individual = "Individual" }
  struct Work: Identifiable { let id: UUID; var name: String; var kind: WorkKind }
  struct PreparedQuestion: Identifiable { let id: UUID; var workID: UUID; var text: String }
  enum AnswerResult { case answered, half, notAnswered, score(Int) }
  struct AskedQuestion { var text: String; var result: AnswerResult }
  struct Defense: Identifiable { let id: UUID; var studentID: UUID; var workID: UUID; var recordedAt: Date; var askedQuestions: [AskedQuestion]; var grade: Int?; var note: String }
  struct Pair { var subjectID: UUID; var group: String; var subgroup: String?; var workID: UUID; var startedAt: Date }
  ```
- Produces (working copy): `struct SubjectState: Codable { var subject: Subject; var students: [Student]; var works: [Work]; var questions: [PreparedQuestion]; var defenses: [Defense]; var outbox: [OutboxOperation] }` (Task 1 declares `enum OutboxOperation: Codable, Equatable {}` with no cases; Task 4 fills it), `struct WorkingCopy: Codable { var subjects: [SubjectState] = []; var pair: Pair? }`, `protocol WorkingCopyStore: AnyObject { func load() throws -> WorkingCopy?; func save(_ copy: WorkingCopy) throws }`, `final class InMemoryWorkingCopyStore`, `final class FileWorkingCopyStore { init(url: URL) }` (JSON, atomic write).
- Produces (facade):
  ```swift
  enum TeacherSessionError: Error, Equatable {
      case emptyName, duplicateSubjectName, unknownSubject, notConnected, alreadyConnected,
           secondIndividualWork, unknownWork, unknownStudent, unknownQuestion, unknownDefense,
           noPair, invalidGrade, invalidScore, emptyQuestion
  }
  @Observable final class TeacherSession {
      init(gateway: any SubjectSpreadsheetGateway, store: any WorkingCopyStore, now: @escaping () -> Date = Date.init, timeZone: TimeZone = .current) throws
      var subjects: [Subject] { get }                       // creation order
      func createSubject(name: String) throws -> Subject
      func connectToNewSpreadsheet(subjectID: UUID) async throws
      func connectToExistingSpreadsheet(subjectID: UUID, spreadsheetID: SpreadsheetID) async throws
      func disconnect(subjectID: UUID) throws
      func spreadsheetURL(subjectID: UUID) -> URL?
  }
  ```
- Sheet layout (`SheetLayout.swift`), exact text:
  - `Students`: header `["ID", "Full Name", "Group", "Subgroup"]`, hidden column 0.
  - `Works`: header `["ID", "Name", "Kind"]`, hidden column 0.
  - `Questions`: header `["ID", "Work ID", "Text"]`, hidden column 0.
  - `Journal`: header `["Defense ID", "Date", "Student ID", "Student", "Group", "Subgroup", "Work", "Attempt", "Grade", "Answered", "Questions", "Comments"]`, hidden columns 0 and 2.
  - `Summary`: rows `[["ID", "", "", "LAB_TOTAL"], ["", "Full Name", "Group", "Lab Total"]]`, hidden row 0, hidden column 0.
- `TestWorld` (`MobileAppTests/Support/TestWorld.swift`): `@MainActor final class TestWorld` with `let sheets: InMemorySubjectSpreadsheet`, `let store: any WorkingCopyStore`, `var now: Date`, `private(set) var session: TeacherSession`; `init(store: any WorkingCopyStore = InMemoryWorkingCopyStore(), today: String = "2026-09-15") throws` (session uses `now: { self.now }`, `timeZone: UTC`); `func setToday(_ day: String)` (12:00 UTC that day); `func restart() throws` (new session, same store and sheets).

- [ ] **Step 1: Write the failing tests** in `MobileAppTests/ConnectingSubjectTests.swift` (`@MainActor struct ConnectingSubjectTests`):
  - `createSubjectTrimsName`: `createSubject(name: "  Web development ")` → `.name == "Web development"`, `subjects.count == 1`.
  - `createSubjectRejectsEmptyAndDuplicate`: `"  "` throws `.emptyName`; after `"Web development"`, `"web DEVELOPMENT"` throws `.duplicateSubjectName`.
  - `connectToNewSpreadsheetCreatesSheets`: after connect, the fake's only spreadsheet is titled `"Web development"`, `sheetTitles == ["Students", "Works", "Questions", "Journal", "Summary"]`; `rows("Journal")[0]` equals the Journal header above; `rows("Summary") == [["ID", "", "", "LAB_TOTAL"], ["", "Full Name", "Group", "Lab Total"]]`; column 0 hidden in all five sheets, column 2 hidden in Journal, row 0 hidden in Summary; `spreadsheetURL(subjectID:) == sheets.url(of: id)`.
  - `twoSubjectsShareExistingSpreadsheet`: teacher spreadsheet with a `"Notes"` sheet; connect `"Web development"` and `"Databases"` to it → titles are `["Notes", "Web development - Students", …, "Web development - Summary", "Databases - Students", …, "Databases - Summary"]` and `rows("Notes")` unchanged.
  - `reconnectDoesNotDuplicateSheets`: connect existing, `disconnect`, connect the same spreadsheet again → still exactly 5 prefixed sheets; connecting while connected throws `.alreadyConnected`.
  - `disconnectKeepsSpreadsheet`: after `disconnect`, `subjects[0].connection == nil`, `spreadsheetURL == nil`, the fake still has the spreadsheet and its sheets.
  - `connectOfflineFails`: `sheets.isOffline = true` → connect throws `GatewayError.offline`; subject stays disconnected.
  - `subjectsSurviveRestart`: `TestWorld(store: FileWorkingCopyStore(url: <temp dir>/wc.json))`, create + connect, `restart()` → same subject name and `connection` present.
- [ ] **Step 2: Run** `…-only-testing:MobileAppTests/ConnectingSubjectTests -quiet`. Expected: build fails (types missing).
- [ ] **Step 3: Implement** the files listed. `TeacherSession` loads the store in `init` (nil → empty `WorkingCopy`) and saves after every mutation. Connecting: create spreadsheet if new; add every missing sheet (by title) with the layout above; set `connection`; then pull (Task 2 fills pull in; here it is a no-op).
- [ ] **Step 4: Run** the suite again. Expected: all pass. Also run all of `MobileAppTests`: the template test still passes.
- [ ] **Step 5: Commit** — `git add MobileApp/Core MobileAppTests && git commit -m "Add Subjects, spreadsheet connection and in-memory Subject Spreadsheet"`

---

### Task 2: Pulling Students, Works and Prepared Questions

**Files:**
- Create: `MobileApp/Core/Domain/StudentOrdering.swift` (name normalization, surname, sorting)
- Create: `MobileApp/Core/Sync/Pull.swift` (an `extension TeacherSession` holding pull)
- Modify: `MobileApp/Core/Session/TeacherSession.swift` (list accessors, `syncNow`, pull on connect)
- Modify: `MobileAppTests/Support/TestWorld.swift`
- Test: `MobileAppTests/PullingListsTests.swift`

**Interfaces:**
- Consumes: Task 1 gateway, fake, `SheetLayout`, `SubjectState`.
- Produces:
  ```swift
  extension TeacherSession {
      func students(subjectID: UUID) -> [Student]                 // sorted by surname (ruling 13)
      func groups(subjectID: UUID) -> [String]                    // distinct, localizedStandardCompare
      func subgroups(subjectID: UUID, group: String) -> [String]  // distinct non-empty
      func works(subjectID: UUID) -> [Work]                       // sheet row order
      func preparedQuestions(subjectID: UUID, workID: UUID) -> [PreparedQuestion]  // sheet row order
      func pull(subjectID: UUID) async throws
      func syncNow() async throws                                 // here: pull every connected Subject
  }
  extension Student { var surname: String }                      // first word of fullName
  func normalizedName(_ raw: String) -> String                    // trim + collapse inner whitespace
  ```
- `TestWorld` gains: `func connectedSubject(_ name: String = "Web development", students: [[String]] = [], works: [[String]] = [], questions: [[String]] = []) async throws -> (subject: Subject, spreadsheet: SpreadsheetID)` — creates and connects to a new spreadsheet, appends the given rows as the teacher, then `syncNow()`; plus `func sheet(_ kind: SheetKind) -> String` returning the unprefixed title.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct PullingListsTests`). Student rows are `[ID, Full Name, Group, Subgroup]`:
  - `handAddedStudentsGetIDsAndSortBySurname`: rows `["", "Shevchenko Taras", "21-1", "21-1/1"]`, `["", "Antonenko Ivan", "21-2"]`, `["", "kovalenko Olha", "21-1", "21-1/2"]` → `students(…).map(\.fullName) == ["Antonenko Ivan", "kovalenko Olha", "Shevchenko Taras"]`; every Students sheet row (after the header) has a column-0 value equal to that student's `id.uuidString`.
  - `groupsAndSubgroupsComeFromStudents`: groups `21-10`, `21-2`, `21-1` → `groups == ["21-1", "21-2", "21-10"]`; `subgroups(group: "21-1") == ["21-1/1", "21-1/2"]`.
  - `renameAndMoveKeepIdentity`: after pull, teacher changes row to `[sameID, "Shevchenko-Bondar Taras", "21-2", ""]`, `syncNow()` → one student with the same `id`, new name, group `21-2`, `subgroup == nil`.
  - `removedStudentDisappears`: teacher deletes the row, `syncNow()` → not in `students`.
  - `duplicateIDGetsNewID`: teacher copies a row including its ID and changes the name to `"Melnyk Petro"` → two students, distinct IDs; the copied row's column 0 now holds the new ID.
  - `messyRowsAreNormalized`: `["", "  Bondar    Oksana ", " 21-1 "]` → `"Bondar Oksana"`, group `"21-1"`; a row with blank Full Name and a row with an ID `"not-a-uuid"` and name `"Melnyk Petro"` → the blank row is ignored, Melnyk gets a UUID written back.
  - `worksKeepSheetOrderAndKinds`: rows `["", "Lab 2", "lab"]`, `["", "Coursework", "Individual"]`, `["", "Lab 1", ""]`, `["", "Project", "individual"]` → `works.map(\.name) == ["Lab 2", "Coursework", "Lab 1"]`, kinds `[.lab, .individual, .lab]`.
  - `questionWorkNameIsResolved`: works `Lab 1`; question rows `["", "lab 1", "What is a closure?"]`, `["", "Lab 9", "Orphan"]` → `preparedQuestions(workID: lab1.id).map(\.text) == ["What is a closure?"]`; that row's column 1 now holds `lab1.id.uuidString`.
  - `pullOfflineKeepsLists`: after a successful pull, teacher adds a student, `isOffline = true` → `syncNow()` throws `GatewayError.offline`; `students` unchanged.
- [ ] **Step 2: Run** `…/PullingListsTests`. Expected: build fails / tests fail.
- [ ] **Step 3: Implement.** Pull reads the three sheets (header row skipped, missing cells = `""`), applies rulings 12–13, writes back assigned IDs with `updateRow([.text(id)], at: row, …)` (and resolved Work IDs with a two-cell `updateRow`), then replaces the Subject's `students`, `works`, `questions`. `syncNow` pulls every connected Subject; connecting now ends with a pull. (Task 6 adds Summary reconcile to the end of pull.)
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Pull Students, Works and Prepared Questions from the Subject Spreadsheet"`

---

### Task 3: Student search

**Files:**
- Modify: `MobileApp/Core/Domain/StudentOrdering.swift` (matching + ranking)
- Modify: `MobileApp/Core/Session/TeacherSession.swift`
- Test: `MobileAppTests/StudentSearchTests.swift`

**Interfaces:**
- Consumes: Task 2 `students(subjectID:)`, `normalizedName`, surname sort.
- Produces: `func searchStudents(subjectID: UUID, query: String, group: String?, subgroup: String?) -> [Student]` (ruling 14).

- [ ] **Step 1: Write the failing tests** (`@MainActor struct StudentSearchTests`) over students `Shevchenko Taras 21-1 21-1/1`, `Kovalenko Olha 21-1 21-1/2`, `Bondarenko Ivan 21-2`, `Antonenko Taras 21-2`, `Koval Petro 21-1 21-1/1`:
  - `findsByAnyPartCaseInsensitive`: `"shev"` → `[Shevchenko Taras]`; `"TARAS"` with no group → `[Antonenko Taras, Shevchenko Taras]`; `"tar shev"` → `[Shevchenko Taras]`; `"xyz"` → `[]`.
  - `groupFirstThenRestOfSubject`: `"ko"` with group `21-2` → `["Antonenko Taras", "Bondarenko Ivan", "Koval Petro", "Kovalenko Olha", "Shevchenko Taras"]` (all five contain "ko"; Group 21-2 first, then the rest by surname); `"koval"` with group `21-2` → `["Koval Petro", "Kovalenko Olha"]`.
  - `subgroupFirst`: `""` with group `21-1`, subgroup `21-1/1` → `["Koval Petro", "Shevchenko Taras", "Antonenko Taras", "Bondarenko Ivan", "Kovalenko Olha"]`.
  - `emptyQueryReturnsEveryoneGroupFirst`: `"  "` with group `21-2` → `["Antonenko Taras", "Bondarenko Ivan", "Koval Petro", "Kovalenko Olha", "Shevchenko Taras"]`.
  - `removedStudentNotFound`: teacher deletes Shevchenko's row, `syncNow()`, `"shev"` → `[]`.
- [ ] **Step 2: Run** `…/StudentSearchTests`. Expected: fail.
- [ ] **Step 3: Implement** `searchStudents` per ruling 14 (`range(of:options: [.caseInsensitive, .diacriticInsensitive])` per word).
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Search Students by any part of the name, selected Group first"`

---

### Task 4: Editing lists in the app, outbox and push

**Files:**
- Create: `MobileApp/Core/Sync/Push.swift` (`extension TeacherSession`: serialized push, upsert/delete by ID)
- Create: `MobileApp/Core/Session/TeacherSession+Lists.swift`
- Modify: `MobileApp/Core/WorkingCopy/WorkingCopy.swift` (`OutboxOperation` cases)
- Modify: `MobileApp/Core/Session/TeacherSession.swift` (`syncNow` = push then pull, ruling 9)
- Test: `MobileAppTests/ListEditingTests.swift`

**Interfaces:**
- Consumes: Tasks 1–2.
- Produces:
  ```swift
  enum OutboxOperation: Codable, Equatable {
      case upsertStudent(UUID), upsertWork(UUID), upsertQuestion(UUID), deleteQuestion(UUID),
           upsertJournal(UUID), deleteJournal(UUID), refreshSummaryCell(studentID: UUID, workID: UUID)
  }
  extension TeacherSession {
      func addStudent(subjectID: UUID, fullName: String, group: String, subgroup: String?) async throws -> Student
      func importStudents(subjectID: UUID, fullNames: String, group: String, subgroup: String?) async throws -> [Student]  // only the added ones
      func addWork(subjectID: UUID, name: String, kind: WorkKind) async throws -> Work
      func addPreparedQuestion(subjectID: UUID, workID: UUID, text: String) async throws -> PreparedQuestion
      func removePreparedQuestion(subjectID: UUID, questionID: UUID) async throws
      func hasPendingChanges(subjectID: UUID) -> Bool
      func pendingChangeCount(subjectID: UUID) -> Int
  }
  ```
  Push semantics (ruling 10): upsert = `readRows`, find the row whose column 0 is the ID → `updateRow`, else `appendRow`; delete = find → `delete(.rows, at:)`, missing → no-op; an operation whose local item no longer exists is dropped. Rows are written as `.text` cells (`Subgroup` blank → `.empty`). `upsertJournal`, `deleteJournal`, `refreshSummaryCell` are handled in Tasks 5–7; until then push treats them as no-ops. Every mutating facade method saves, then attempts a push and ignores its error.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct ListEditingTests`):
  - `addStudentWritesRow` (Subject with no Students yet): `addStudent(fullName: " Bondar  Oksana", group: "21-1", subgroup: "21-1/2")` → Students sheet last row `[id, "Bondar Oksana", "21-1", "21-1/2"]`; `cell(Students, "C2").content == .text("21-1")`; `students` contains it.
  - `listEditsNeedConnection`: on a disconnected Subject `addStudent` throws `.notConnected`.
  - `importSkipsBlankAndDuplicateLines`: existing `Bondar Oksana 21-2`; `importStudents(fullNames: "Bondar Oksana\n\n  Melnyk   Petro \nmelnyk petro\nShevchenko Taras", group: "21-2", subgroup: nil)` → returns names `["Melnyk Petro", "Shevchenko Taras"]`; Students sheet has 3 data rows.
  - `addWorkAndRefuseSecondIndividual`: `addWork("Lab 2", .lab)` → Works row `[id, "Lab 2", "Lab"]`; `addWork("Coursework", .individual)` ok; `addWork("Project", .individual)` throws `.secondIndividualWork`; `addWork("  ", .lab)` throws `.emptyName`.
  - `preparedQuestionsAddAndRemove`: add `"What is a closure?"` to Lab 1 → Questions row `[qid, lab1.id.uuidString, "What is a closure?"]`; remove it → gone from the sheet and from `preparedQuestions`; adding to an unknown Work throws `.unknownWork`.
  - `offlineEditIsPendingThenSynced`: `isOffline = true`; `writeCount` before == after `addStudent`; `hasPendingChanges == true`; `isOffline = false`, `syncNow()` → row present, `hasPendingChanges == false`.
  - `pushBeforePull`: offline `addStudent("Bondar Oksana")`; teacher appends `["", "Melnyk Petro", "21-1"]`; online `syncNow()` → `students` has both.
  - `retriedPushDoesNotDuplicate`: `failNextWriteAfterApplying = true`; `addStudent("Bondar Oksana")` → pending true; `syncNow()` → exactly one Students row whose column 0 is that ID; pending false.
- [ ] **Step 2: Run** `…/ListEditingTests`. Expected: fail.
- [ ] **Step 3: Implement** the outbox, push and list methods.
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Add Students, Works and Prepared Questions from the app through a synced outbox"`

---

### Task 5: Pair and recording a Defense to the Journal

**Files:**
- Create: `MobileApp/Core/Domain/DefenseRules.swift`
- Create: `MobileApp/Core/Session/TeacherSession+Defenses.swift`
- Modify: `MobileApp/Core/Sync/Push.swift` (`upsertJournal`, `deleteJournal`)
- Test: `MobileAppTests/RecordingDefenseTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4.
- Produces:
  ```swift
  enum QuestionSource: Equatable { case prepared(UUID), typed(String) }
  struct AskedQuestionInput: Equatable { var source: QuestionSource; var result: AnswerResult }
  struct DefenseRecord: Identifiable, Equatable {
      let id: UUID; let studentID: UUID; let studentName: String; let workID: UUID
      let date: String; let attempt: Int; let askedQuestions: [AskedQuestion]; let grade: Int?; let note: String
  }
  extension TeacherSession {
      var pair: Pair? { get }
      func startPair(subjectID: UUID, group: String, subgroup: String?, workID: UUID) throws
      func endPair()
      func pairDefenses() -> [DefenseRecord]                                   // newest first (ruling 16)
      func previousDefenses(studentID: UUID, workID: UUID) -> [DefenseRecord]  // oldest first
      func recordDefense(studentID: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord
  }
  enum DefenseRules {
      static func attemptNumbers(of defenses: [Defense]) -> [UUID: Int]       // one Student × Work, ruling 16
      static func resultText(_ result: AnswerResult) -> String                // "answered" | "half" | "not answered" | "7"
      static func answeredSummary(of questions: [AskedQuestion]) -> CellContent  // ruling 6: .text("1.5/3") or .number(8)
      static func noteLines(_ note: String) -> [String]                       // trimmed, non-empty lines
      static func day(_ date: Date, in timeZone: TimeZone) -> String          // "YYYY-MM-DD"
  }
  ```
  Journal row (ruling 6), all `.text` except Attempt and Grade as `.number`, blanks `.empty`: `[Defense ID, Date, Student ID, Student, Group, Subgroup, Work, Attempt, Grade, Answered, Questions, Comments]` where Questions = lines `"<text> — <resultText>"` joined by `"\n"`, Comments = lines `"• <line>"` joined by `"\n"`, Answered = `answeredSummary` (a number stays `.number`). Student/Group/Subgroup/Work are the current names; a Journal upsert for a Student no longer in the list is dropped (the existing row stays).
  Recording: requires `pair` (`.noPair`), the Student in the pair's Subject (`.unknownStudent`), grade/score in 1…10 (`.invalidGrade`/`.invalidScore`), typed text non-empty after trim (`.emptyQuestion`), prepared ID known for the pair's Work (`.unknownQuestion`). Typed questions become Prepared Questions (ruling 15) with `upsertQuestion` queued. `recordedAt = now()`. Queues `upsertJournal(id)`.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct RecordingDefenseTests`), Subject with student `Shevchenko Taras 21-1 21-1/1`, works `Lab 1` (Lab), `Lab 2` (Lab), prepared `"What is a closure?"` on Lab 1, `today = "2026-09-15"`, `startPair(group: "21-1", subgroup: nil, workID: lab1)`:
  - `recordWithoutPairFails`: `endPair()` then `recordDefense` throws `.noPair`.
  - `journalRowHasEveryColumn`: questions `[prepared closure: .answered, typed "Explain ARC": .half]`, grade nil, note `"Good start\n\n  Needs practice "` → Journal has one data row equal to `[defID, "2026-09-15", studentID, "Shevchenko Taras", "21-1", "21-1/1", "Lab 1", "1", "", "1.5/2", "What is a closure? — answered\nExplain ARC — half", "• Good start\n• Needs practice"]`; `cell(Journal, "H2").content == .number(1)`, `cell("J2").content == .text("1.5/2")`.
  - `gradeAndScoresInJournal`: grade 7, questions `[.answered, .score(6)]` → Grade column `"7"`; Answered column `"8"` (round((10+6)/2)).
  - `noQuestionsNoGradeSaves`: `recordDefense(questions: [], grade: nil, note: "")` → Answered `"0/0"`, Questions and Comments empty.
  - `typedQuestionJoinsPreparedOnce`: typed `"Explain ARC"` → `preparedQuestions(Lab 1).map(\.text) == ["What is a closure?", "Explain ARC"]` and a Questions sheet row for it; then another Defense with typed `"  what is a CLOSURE? "` → still 2 prepared questions.
  - `attemptsAcrossRetakes`: record on `2026-09-15`, `setToday("2026-09-22")`, record again → returned attempts `1`, `2`; `previousDefenses(studentID, lab1).map(\.attempt) == [1, 2]` with dates `["2026-09-15", "2026-09-22"]`; a Defense on Lab 2 (new pair) has attempt `1`; Journal Attempt column `["1", "2", "1"]`.
  - `validationErrors`: grade `0` and `11` → `.invalidGrade`; `.score(0)` / `.score(11)` → `.invalidScore`; typed `"   "` → `.emptyQuestion`; random student ID → `.unknownStudent`. Nothing written to Journal.
  - `pairListsOnlyThisPair`: record A; `startPair` again (same Work) and record B → `pairDefenses().map(\.id) == [B]`; record C → `[C, B]`.
- [ ] **Step 2: Run** `…/RecordingDefenseTests`. Expected: fail.
- [ ] **Step 3: Implement** the files listed.
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Record Defenses during a pair and write them to the Journal"`

---

### Task 6: Summary layout

**Files:**
- Create: `MobileApp/Core/Domain/SummaryLayout.swift`
- Create: `MobileApp/Core/Sync/SummaryReconcile.swift` (`extension TeacherSession`)
- Modify: `MobileApp/Core/Sync/Pull.swift` (reconcile at the end of pull), `MobileApp/Core/Sync/Push.swift` (reconcile once at the start of a push whose outbox holds `upsertStudent`, `upsertWork` or `refreshSummaryCell`)
- Test: `MobileAppTests/SummaryLayoutTests.swift`

**Interfaces:**
- Consumes: Tasks 1–5.
- Produces:
  ```swift
  enum LayoutStep: Equatable { case delete(at: Int), insert(id: String, at: Int), move(from: Int, to: Int) }
  enum SummaryLayout {
      static let labTotalMarker = "LAB_TOTAL"
      static let firstWorkColumn = 3, firstStudentRow = 2                       // 0-based: D, row 3
      static func steps(current: [String], target: [String]) -> [LayoutStep]   // indices relative to the block
      static func columnLetter(_ index: Int) -> String                         // 0 → "A", 25 → "Z", 26 → "AA"
      static func labTotalFormula(row: Int, labCount: Int) -> String           // ruling 4, row 0-based
      static func isAppLabTotalFormula(_ formula: String) -> Bool
  }
  ```
  `steps` algorithm (not determined by the signature): first `delete` every current ID absent from target, from the highest index down; then walk target positions `i`: if `current[i] == target[i]` continue; if `target[i]` is at `j > i` emit `move(from: j, to: i)`; otherwise `insert(id:, at: i)`; apply each step to `current` as you go.
  Target columns = Lab IDs in Works order, `LAB_TOTAL`, then the Individual Work ID if any. Target rows = active Student IDs sorted by surname. Reconcile reads the Summary once, applies column steps then row steps through `insert`/`delete`/`move`, then writes only cells whose text differs: row-0 markers, row-1 headers (Work names, `Lab Total`), and per Student row column 0 (ID), B (Full Name), C (Group). Lab Total per ruling 4 (`readCell` to check). Rulings 1–3 bound the block.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct SummaryLayoutTests`). Students `Shevchenko Taras 21-1`, `Antonenko Ivan 21-2`; works rows `Lab 1` (Lab), `Coursework` (Individual), `Lab 2` (Lab):
  - `layoutAfterPull`: `rows(Summary)` == `[["ID", "", "", lab1, lab2, "LAB_TOTAL", cw], ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab Total", "Coursework"], [antonenkoID, "Antonenko Ivan", "21-2"], [shevchenkoID, "Shevchenko Taras", "21-1"]]` (IDs as `uuidString`); `cell(Summary, "F3").content == .formula("=IFERROR(AVERAGE(D3:E3),\"\")")`, `F4` likewise with row 4.
  - `newLabInsertsColumnAndKeepsTeacherCells`: teacher sets `E3` background `.custom("green")` and other formatting `"bold"`; `addWork("Lab 3", .lab)` → row 1 headers `["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab 3", "Lab Total", "Coursework"]`; `E3` still green + bold; `G3` formula `=IFERROR(AVERAGE(D3:F3),"")`.
  - `reorderedWorksMoveColumns`: teacher sets `D3` (Lab 1) background `.custom("red")`, then moves the Lab 2 row above Lab 1 in Works; `syncNow()` → headers `Lab 2, Lab 1` in D, E; `E3` is red.
  - `labTotalOverrideStays`: teacher sets `F3` to `.number(9)`; `addWork("Lab 3", .lab)` → `G3 == .number(9)` (moved, not rewritten) while `G4` holds the app formula for D4:F4.
  - `newStudentRowInsertedSorted`: `addStudent("Kovalenko Olha", "21-1")` → Student rows in order Antonenko, Kovalenko, Shevchenko; Kovalenko's Lab Total has the app formula for its row.
  - `renamedStudentMovesRow`: teacher renames Antonenko to `"Yaremenko Ivan"` in Students → Summary rows Shevchenko, Yaremenko; name cell updated; a background the teacher set on Antonenko's `D3` is now at `D4`.
  - `removedStudentRowDeleted`: teacher deletes Shevchenko's Students row, `syncNow()` → Summary has one Student row.
  - `foreignCellsUntouched`: teacher writes `"Notes"` in row 2 of the first column after the block and `"x"` in that column for row 3, and a row after the block with `["", "Comment"]`; add a Lab and a Student → those cells hold the same text (shifted only by the inserted column/row).
  - `noLabsFormula`: Subject with only `Coursework` → Lab Total cells hold `=IFERROR(AVERAGE(""),"")`.
- [ ] **Step 2: Run** `…/SummaryLayoutTests`. Expected: fail.
- [ ] **Step 3: Implement** the files listed.
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Keep the Summary layout in step with Students and Works"`

---

### Task 7: Summary cells, editing and deleting Defenses

**Files:**
- Modify: `MobileApp/Core/Domain/DefenseRules.swift` (`summaryValue`, `summaryNote`)
- Modify: `MobileApp/Core/Session/TeacherSession+Defenses.swift` (`updateDefense`, `deleteDefense`; queue `refreshSummaryCell`)
- Modify: `MobileApp/Core/Sync/Push.swift` (`refreshSummaryCell`), `MobileApp/Core/Sync/SummaryReconcile.swift` (fill inserted rows)
- Test: `MobileAppTests/SummaryCellTests.swift`

**Interfaces:**
- Consumes: Tasks 5–6.
- Produces:
  ```swift
  extension DefenseRules {
      static func summaryValue(latest: Defense?) -> CellContent   // grade → .number; else answeredSummary; nil → .empty
      static func summaryNote(_ defenses: [Defense], attempts: [UUID: Int], timeZone: TimeZone) -> String?  // nil when empty
  }
  extension TeacherSession {
      func updateDefense(id: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord
      func deleteDefense(id: UUID) async throws
  }
  ```
  Note block (exact; empty sections omitted; blocks newest first joined by `"\n----------\n"`):
  ```
  Date: 2026-09-15
  Attempt: 2
  Grade: 7                      ← or "Answered: 1.5/3" / "Average: 8" (ruling 6)
  Questions:
  • What is a closure? — answered
  Comments:
  • Good start
  ```
  `refreshSummaryCell`: find the Student row and Work column in the block (skip if either is missing); Defenses remain → `writeCell(summaryValue, note: .set(note), whiteBackground: true)`; none → `writeCell(.empty, note: .clear, whiteBackground: false)`. Record, update and delete each queue `refreshSummaryCell`; update queues `upsertJournal(id)`; delete queues `deleteJournal(id)` and `upsertJournal` for every remaining Defense of that Student × Work (renumbering). `updateDefense`/`deleteDefense` throw `.unknownDefense` for an unknown ID; update validates like record. A Summary row inserted by reconcile is filled from local Defenses with value and note only (`whiteBackground: false`).

- [ ] **Step 1: Write the failing tests** (`@MainActor struct SummaryCellTests`), Subject from Task 6 plus prepared questions as needed; Shevchenko's Lab 1 cell is `D4`:
  - `gradeWins`: grade 7 → `D4 == .number(7)`.
  - `statusesShowAnsweredOverAsked`: `[.answered, .answered, .half]` no grade → `.text("2.5/3")`.
  - `scoresShowRoundedAverage`: `[.answered, .half, .score(8)]` → `.number(8)` (23/3 ≈ 7.67).
  - `noQuestionsShowsZeroOverZero`: `.text("0/0")`.
  - `noDefenseCellEmpty`: Antonenko's `D3 == .empty`, note nil.
  - `latestDefenseDecidesValueAndNoteListsAll`: 2026-09-15 `[closure: .notAnswered]` grade nil note `"Revise closures"`; 2026-09-22 `[closure: .answered, typed "Explain ARC": .half]` grade 7 → `D4 == .number(7)`; note == `"Date: 2026-09-22\nAttempt: 2\nGrade: 7\nQuestions:\n• What is a closure? — answered\n• Explain ARC — half\n----------\nDate: 2026-09-15\nAttempt: 1\nAnswered: 0/1\nQuestions:\n• What is a closure? — not answered\nComments:\n• Revise closures"`.
  - `newDefenseTurnsCellWhiteAndKeepsOtherFormatting`: teacher sets `D4` background `.custom("green")`, formatting `"bold"`, content `.number(9)` (Final Grade); record → background `.white`, formatting `"bold"`, value from the Defense.
  - `otherStudentsDefenseLeavesFinalGradeAlone`: teacher sets `D4 = .number(9)` + green; record for Antonenko → `D4` still `.number(9)`, green.
  - `editRewritesCellAndJournalRow`: record grade 5, teacher sets `D4` green, `updateDefense` grade 8 → `D4 == .number(8)`, white, note says `Grade: 8`; Journal still one data row with Grade `"8"`.
  - `deleteOnlyDefenseClearsCellKeepsColour`: record, teacher sets `D4` green, `deleteDefense` → `D4 == .empty`, note nil, background green; Journal has no data rows.
  - `deleteRenumbersAttempts`: three Defenses on Lab 1 (days 15, 22, 29), delete the first → `previousDefenses.map(\.attempt) == [1, 2]`; Journal Attempt column `["1", "2"]`; note's first block says `Attempt: 2`.
  - `removedStudentKeepsJournal`: record for Shevchenko with grade 7, teacher deletes his Students row, `syncNow()` → Summary has only Antonenko; Journal still has the row.
  - `restoredStudentRowIsRefilled`: after the above, teacher re-adds the Students row with the same ID, `syncNow()` → `D4 == .number(7)`, its note has one block, background `.none` (not white).
- [ ] **Step 2: Run** `…/SummaryCellTests`. Expected: fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Write Summary cells from Defenses and support editing and deleting Defenses"`

---

### Task 8: Offline recording, restart and retries end to end

**Files:**
- Test: `MobileAppTests/OfflineSyncTests.swift`
- Modify (only if a test fails): `MobileApp/Core/Sync/Push.swift`, `MobileApp/Core/Session/*.swift`, `MobileApp/Core/WorkingCopy/*.swift`

**Interfaces:**
- Consumes: everything above; nothing new is produced.

- [ ] **Step 1: Write the tests** (`@MainActor struct OfflineSyncTests`), Subject as in Task 7:
  - `specScenarioOfflineThenSync`: `isOffline = true`; record `[.answered, .answered, .half]`; Journal has only its header, `writeCount` unchanged, `hasPendingChanges == true`; `isOffline = false`, `syncNow()` → Journal 1 data row, `D4 == .text("2.5/3")`, background `.white`, note has exactly one block (no `----------`), pending false.
  - `pendingSurvivesRestart`: `TestWorld(store: FileWorkingCopyStore(…))`; offline: start pair, record, `restart()` → `pair` restored, `previousDefenses` has the Defense, `hasPendingChanges == true`; online `syncNow()` → Journal row present.
  - `retriedDefensePushDoesNotDuplicate`: `failNextWriteAfterApplying = true`; record → `syncNow()` → Journal has exactly 1 data row with that Defense ID; note one block.
  - `syncNowOfflineThrows`: offline `syncNow()` throws `GatewayError.offline`; pending unchanged.
  - `offlineEditAndDeleteSettle`: offline: record A and B (same Student, Lab 1), edit A's grade to 6, delete B; online `syncNow()` → Journal exactly one row (A, Attempt `"1"`, Grade `"6"`); `D4 == .number(6)`.
  - `concurrentRecordsBothSurvive`: `async let a = recordDefense(Shevchenko…)`, `async let b = recordDefense(Antonenko…)`; await both → `pairDefenses().count == 2`; Journal 2 data rows; pending false.
- [ ] **Step 2: Run** `…/OfflineSyncTests`. Expected: each test either passes (behaviour already delivered) or fails pointing at a real gap; list which in the report.
- [ ] **Step 3: Fix** any failing behaviour in the owning file, keeping rulings 9–10.
- [ ] **Step 4: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 5: Commit** — `"Cover offline recording, restarts and retried pushes end to end"`

---

### Task 9: Removing a Subject, automatic cleanup, off-main saves and performance guards

Implements the spec's "Speed, battery and storage" stories 57–61 and *Device footprint* as far as the core goes. Backoff retries, the ephemeral URL session and batched Sheets writes belong to Plans 2–3.

**Files:**
- Modify: `MobileApp/Core/WorkingCopy/WorkingCopyStore.swift` (background, coalesced save; `flush`)
- Modify: `MobileApp/Core/WorkingCopy/WorkingCopy.swift` (`lastHousekeeping: Date?`)
- Modify: `MobileApp/Core/Session/TeacherSession.swift` (`removeSubject`; new error case)
- Create: `MobileApp/Core/Session/Housekeeping.swift` (`extension TeacherSession`)
- Modify: `MobileAppTests/Support/TestWorld.swift` (`restart()` flushes first; reference data set builder)
- Test: `MobileAppTests/DeviceFootprintTests.swift`, `MobileAppTests/PerformanceTests.swift`

**Interfaces:**
- Consumes: everything above.
- Produces:
  ```swift
  protocol WorkingCopyStore: AnyObject {
      func load() throws -> WorkingCopy?
      func save(_ copy: WorkingCopy)          // returns at once; never blocks the main thread on encoding or disk
      func flush() async throws               // waits for the latest save; rethrows the last save error
  }
  extension TeacherSessionError { case hasPendingChanges }   // add the case to the enum
  extension TeacherSession {
      func removeSubject(subjectID: UUID, discardingPendingChanges: Bool = false) throws
      func performHousekeepingIfDue(temporaryDirectory: URL, cachesDirectory: URL) async
  }
  ```
  `FileWorkingCopyStore.save` hands the value to a serial background executor that encodes and writes atomically; while a write is running, newer saves replace the queued one (latest wins, at most one in flight). `InMemoryWorkingCopyStore` stays synchronous. `removeSubject` throws `.hasPendingChanges` when the Subject's outbox is non-empty unless `discardingPendingChanges`; it removes the Subject's whole `SubjectState`, clears `pair` if it belonged to it, and never calls the gateway. `performHousekeepingIfDue` runs when `lastHousekeeping` is nil or ≥ 24 h before `now()`: deletes every item inside the two directories (not the directories), clears a `pair` whose Subject no longer exists, sets `lastHousekeeping = now()`; it never removes Defenses of an existing Subject.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct DeviceFootprintTests`), Subject as in Task 7:
  - `removeSubjectLeavesSpreadsheet`: record a Defense, sync, `removeSubject` → `subjects` empty, `pair == nil`; the fake's spreadsheet still has its Journal row; `writeCount` unchanged by the removal.
  - `removeWithPendingChangesNeedsConfirmation`: offline record → `removeSubject` throws `.hasPendingChanges` and the Subject stays; `removeSubject(…, discardingPendingChanges: true)` removes it.
  - `removedSubjectStaysRemovedAfterRestart`: file store; remove; `restart()` → `subjects` empty.
  - `housekeepingCleansTemporaryFilesOncePerDay`: temp dirs each holding a file and a subfolder → after `performHousekeepingIfDue` both are empty; put a file back, call again the same day → file still there; `setToday` +1 day, call again → gone.
  - `housekeepingKeepsDefenses`: record 2 Defenses, run housekeeping, `restart()` → `previousDefenses` still has both.
  - `saveDoesNotLoseLatestState`: file store; record 20 Defenses in a row without awaiting anything but the calls themselves; `restart()` (which flushes) → all 20 present.
- [ ] **Step 2: Write the performance tests** (`@MainActor struct PerformanceTests`) on the reference data set — 1 Subject, 500 Students, 30 Works, 3000 Defenses — built through `TestWorld` with the fake offline while recording (so pushes fail fast); measure with `ContinuousClock`, median of 5 runs:
  - `searchPerKeystrokeUnder50ms`: `searchStudents` for `"s"`, `"sh"`, `"she"`, `"shev"` each < 50 ms.
  - `recordingADefenseUnder100ms`: one more `recordDefense` (offline) < 100 ms.
  - `loadingTheWorkingCopyUnder1s`: `restart()` with a file store (after flush) < 1 s.
  - `workingCopyUnder2MB`: after flush, the store's file is < 2 MB.
- [ ] **Step 3: Run** `…/DeviceFootprintTests` and `…/PerformanceTests`. Expected: footprint tests fail (API missing); performance tests may pass or fail — record each result.
- [ ] **Step 4: Implement** the store change, `removeSubject` and housekeeping; if a performance test fails, fix the cause in the owning code (e.g. avoid re-sorting all Students per keystroke, avoid recomputing attempt numbers over all Defenses) and record what you changed.
- [ ] **Step 5: Run** all `MobileAppTests`. Expected: pass.
- [ ] **Step 6: Commit** — `"Remove Subjects, clean up temporary data, save off the main thread, guard performance"`
