# Sheet Modules and Batched Writes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every spreadsheet write a single ordered, atomic batch per sheet operation, with one ID rule and one module per sheet, so the first pull of 500 Students and saving a Defense each cost a small fixed number of requests.

**Architecture:** `SubjectSpreadsheetGateway` gains `batchUpdate(_:in:)` (mirrors Sheets `spreadsheets.batchUpdate`) and `readColumn`; its per-call mutation methods go away. Students, Works, Questions and Journal go through `IDKeyedSheet` (header offset, ID column, claims on pull, upsert/delete planning on push) with a small column codec per list. The Summary goes through `SummarySheet`, one deep module that reads the sheet once and plans layout and cell changes against a local model without writing. Push sends one batch per run: the longest prefix of the outbox (at most 200 operations) that can be built, across sheets, with any Summary layout first.

**Tech Stack:** Swift 6, SwiftUI app target with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, Swift Testing, Foundation only.

**Spec:** `docs/specs/0001-defense-recording.md` and the binding design notes `docs/superpowers/plans/2026-12-08-sheet-modules-design-notes.md` (vocabulary: `GLOSSARY.md`; rationale: `docs/adr/0001-google-sheet-is-the-master-copy.md`). Conventions follow `docs/superpowers/plans/2026-12-07-defense-recording-core.md`.

**Not in this plan** (design notes, decision 8): the Google adapter and Sign-In (Plan 2), returning from the facade before push and working-copy schema versioning (Plan 3), the F4 multi-Subject guard, the Lab Total explicit-cell formula. The optional "one value for a Student's Defenses of a Work" is not taken.

## Global Constraints

- iOS 18.0 minimum, Swift 6, app target default isolation `MainActor`. The test target is not MainActor by default: every suite is `@MainActor`.
- Foundation and the Swift standard library only.
- Swift Testing (`import Testing`, `@testable import MobileApp`).
- **One seam:** tests drive only `TeacherSession` and `InMemorySubjectSpreadsheet`. They assert facade results, the fake's cells, and the fake's request logs (`reads`, `writeBatches`). No test names `IDKeyedSheet`, `SummarySheet`, `SheetRow`, `IDClaims`, the codecs, `WorkingCopy` or the outbox.
- **Behaviour is preserved:** the 98 existing tests stay green. The only edits to them are the renames listed in Task 1 and the extended request test in Task 5.
- **One ID rule:** every ID cell is read with `UUID(sheetCell:)` and every ID is written with `CellContent.id(_:)` (the canonical uppercase `uuidString` as text). No other code matches IDs by their text.
- **Replace, don't layer:** a per-call gateway mutation method is removed in the task that leaves it unused (Task 3: `appendRow`; Task 4: `updateRow`, `insert`, `delete`, `move`; Task 5: `writeCell`). The fake keeps its `teacher…` helpers.
- Callers never send an empty change list; the gateway also makes no request for one.
- **Push runs** (amended decision 5): a run is the longest prefix of the outbox, at most 200 operations, that can be built. It reads each needed ID column once and the Summary at most once per push, and it sends one batch in outbox order, with any Summary layout changes first. Its operations leave the outbox only after that batch succeeds, and only while they are still at the front. Task 3 builds this for the ID-keyed sheets, and it is complete after Task 5.
- `pullLists` and `pushOutbox` run inside a `SyncGate` body. The sheet modules never call `push`, `commitAndPush` or `syncSubject`: calling them from inside the gate deadlocks.
- Synchronized folders: create, delete and rename files on disk with git (`git rm` for deletions). Do not edit `project.pbxproj`.
- Commit messages have no `Co-Authored-By` or other Claude attribution lines.
- Test command (from the worktree root). Use `-only-testing:MobileAppTests/<Suite>` for a suite, `-only-testing:MobileAppTests/<Suite>/<test>()` for one test (the trailing `()` is required), or `-only-testing:MobileAppTests` for everything:
  `xcodebuild test -project MobileApp.xcodeproj -scheme MobileApp -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData -only-testing:MobileAppTests -quiet`

## Decisions beyond the design notes (rulings)

1. **Batch shape.** `SheetChange` is one enum. Every case names its sheet, so one `batchUpdate` can change several sheets of one spreadsheet, as Sheets allows.
2. **New rows.** A row whose ID is not in the sheet is written by `.insert(.rows, at: r)` followed by `.writeRow(cells, row: r)`, where `r` is the row after the last non-empty cell of the ID column. The ID column cannot show the teacher's hand-added rows that have no ID yet. Inserting first pushes those rows down instead of writing over them, and it also grows the grid. As a result, a new row lands above such teacher rows, not below them as `appendRow` put it.
3. **Pull claims** for Students, Works and Questions go out as one batch, ordered Students, Works, Questions. The lists are replaced only after that batch succeeds.
4. **Reads.** `readRows` stays and is used only by pull, which wants the displayed text the teacher sees. `readColumn` returns one column's displayed text from row 0, with trailing empty cells trimmed.
5. **Retyped IDs** (lower case, spaces) are matched and left as typed: nothing rewrites them. A Questions Work ID cell is written back only when it does not hold the Work's ID under the ID rule, which means it held the Work's name.
6. **An operation that cannot be built** is an `upsertJournal` of a Defense whose Student or Work is gone, which in practice cannot happen. The run ends just before it. If it is the run's first operation, push throws and everything stays pending.
7. **Summary model lifetime.** A pull makes one `SummarySheet` and so does a push. It reads the sheet at most once and never writes. `layOutChanges()` and `cellChanges` return changes and update the model as if they were applied. The owner sends them; a failed batch makes the owner throw and drop the module, so a model that has run ahead of the sheet is never used. `layOutChanges()` returns [] when the lists match those of its last plan.
8. **Fake request logs.** `reads: [String]` holds the title of the sheet each read request read (`""` for `sheetTitles`). `writeBatches: [Set<String>]` holds, for each mutating request that applied, the titles of the sheets it changed. `createSpreadsheet` changes `[]` and `addSheet` changes `[title]`. `failNextBatchBeforeApplying` and `failNextBatchAfterApplying` cover every mutating request.
9. **The fake's batch semantics** (order, atomicity, failure injection) are tested directly on `InMemorySubjectSpreadsheet` in their own suite. The fake is the seam's spreadsheet side, and Plan 2's adapter must match it.
10. **Runs span sheets** (amended decision 5): see Global Constraints. The cap is `TeacherSession.maxRunLength = 200`. Task 3 builds runs from the ID-keyed sheets' operations; Task 5 adds the Summary's.
11. The `LAB_TOTAL` marker is matched after trimming whitespace.
12. **Summary layout goes at the start of the run's batch,** not in a batch of its own. The module then only plans and never writes, so its interface is two planning methods, and the same `layOutChanges()` serves pull, which sends it alone.

## Review Focus

1. A teacher's hand-added row without an ID below the app's rows (a Student typed in before the next pull, a note row at the bottom of the Journal) must never be overwritten by a row the app adds. Covered by Task 3 `newJournalRowLeavesTeachersRowsAlone` and the existing `pushBeforePull`.
2. The Summary model reused within one push must reflect the rows and columns the same push inserted. Otherwise a Defense of a Student added offline lands nowhere or in the wrong row. Covered by Task 5 `defenseOfStudentAddedOfflineFillsNewRow`.
3. A batch the spreadsheet rejects partway must change nothing and leave the operations pending. Covered by Task 1 `batchWithABadChangeAppliesNothing` and Task 4 `failedLayoutBatchLeavesSummaryAsItWas`.
4. A Summary Student row the teacher copied together with its hidden ID must not make the layout loop, move rows or write anything. Covered by Task 4 `copiedSummaryRowIsLeftAlone`.
5. A backlog longer than one run (over 200 operations after a long offline stretch) must be split. Every operation must be written exactly once, in order, with nothing left pending. Covered by Task 3 `backlogOver200OperationsIsSplitIntoRuns`.

---

### Task 1: One ID rule, the batch call and the fake's batch support

**Files:**
- Create: `MobileApp/Core/Gateway/SheetID.swift`
- Modify: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift` (add `SheetChange`, `readColumn`, `batchUpdate` to the protocol at lines 44-62)
- Modify: `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (gateway section lines 130-224, internals lines 309-326)
- Modify (ID rule at every comparison and every ID write): `MobileApp/Core/Sync/Pull.swift:91-116`, `MobileApp/Core/Sync/Push.swift:117-139`, `MobileApp/Core/Sync/SummaryReconcile.swift:44-70, 193-215`, `MobileApp/Core/Domain/SummaryLayout.swift:60-66`, `MobileApp/Core/Session/TeacherSession+Defenses.swift:123-125`
- Modify (renames only): `MobileAppTests/ListEditingTests.swift:80,84,110`, `MobileAppTests/OfflineSyncTests.swift:55,59,91`, `MobileAppTests/SummaryLayoutTests.swift:160,163`, `MobileAppTests/DeviceFootprintTests.swift:47,55`
- Test: `MobileAppTests/InMemorySpreadsheetTests.swift`, `MobileAppTests/IDMatchingTests.swift`

**Interfaces:**
- Produces (`SheetID.swift`):
  ```swift
  extension UUID {
      /// The one ID rule: the cell's text, trimmed of whitespace and newlines, parsed as a UUID in any letter case.
      init?(sheetCell text: String)
  }
  extension CellContent {
      /// How the app writes an ID: `.text(id.uuidString)`.
      static func id(_ id: UUID) -> CellContent
  }
  ```
- Produces (gateway):
  ```swift
  /// One change in a batch; rows and columns are 0-based and refer to the sheet as the earlier changes left it.
  enum SheetChange: Equatable, Sendable {
      case insert(Dimension, at: Int, sheet: String)
      case delete(Dimension, at: Int, sheet: String)
      /// Array semantics, like the old `move`.
      case move(Dimension, from: Int, to: Int, sheet: String)
      /// Overwrites cells 0..<values.count of `row`; notes, backgrounds and other cells untouched.
      case writeRow([CellContent], row: Int, sheet: String)
      /// `whiteBackground: false` leaves the background as it is.
      case writeCell(CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String)
      var sheet: String { get }
  }
  // added to SubjectSpreadsheetGateway:
  /// Displayed text of one column from row 0, trailing empty cells trimmed; one request.
  func readColumn(_ column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws -> [String]
  /// Applies `changes` in order as one request, all or none. An empty list makes no request.
  func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws
  ```
- Produces (fake; replaces `writeCount`, `readCount`'s storage and `failNextWriteAfterApplying`):
  ```swift
  var failNextBatchBeforeApplying: Bool   // next mutating request throws .offline without applying, then resets
  var failNextBatchAfterApplying: Bool    // next mutating request applies, throws .offline, then resets
  private(set) var reads: [String]        // ruling 8
  private(set) var writeBatches: [Set<String>]  // ruling 8
  var readCount: Int { reads.count }
  var writeBatchCount: Int { writeBatches.count }
  ```

- [ ] **Step 1: Write the failing fake tests** in `MobileAppTests/InMemorySpreadsheetTests.swift` (`@MainActor struct InMemorySpreadsheetTests`). Use the helper `spreadsheet() -> (sheets: InMemorySubjectSpreadsheet, id: SpreadsheetID)`, which makes a spreadsheet `"T"` with the teacher sheet `"S"` holding rows `[["a"], ["b"]]`:
  ```swift
  @Test func batchAppliesChangesInOrder() async throws {
      let (sheets, id) = spreadsheet()
      try await sheets.batchUpdate([
          .insert(.rows, at: 1, sheet: "S"),
          .writeRow([.text("x"), .number(2)], row: 1, sheet: "S"),
          .move(.rows, from: 2, to: 0, sheet: "S"),
          .writeCell(.text("n"), note: .set("note"), whiteBackground: true, row: 0, column: 1, sheet: "S"),
      ], in: id)
      #expect(sheets.rows("S", in: id) == [["b", "n"], ["a"], ["x", "2"]])
      #expect(sheets.cell("S", "B1", in: id).note == "note")
      #expect(sheets.cell("S", "B1", in: id).background == .white)
      #expect(sheets.writeBatches == [["S"]])
  }
  @Test func batchWithABadChangeAppliesNothing() async throws {
      let (sheets, id) = spreadsheet()
      await #expect(throws: GatewayError.indexOutOfRange) {
          try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .delete(.rows, at: 5, sheet: "S")], in: id)
      }
      await #expect(throws: GatewayError.sheetNotFound("Missing")) {
          try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .writeRow([.text("y")], row: 0, sheet: "Missing")], in: id)
      }
      #expect(sheets.rows("S", in: id) == [["a"], ["b"]])
      #expect(sheets.writeBatchCount == 0)
  }
  @Test func failBeforeApplyingChangesNothing() async throws {
      let (sheets, id) = spreadsheet()
      sheets.failNextBatchBeforeApplying = true
      await #expect(throws: GatewayError.offline) { try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S")], in: id) }
      #expect(sheets.rows("S", in: id) == [["a"], ["b"]])
      #expect(sheets.writeBatchCount == 0)
      #expect(!sheets.failNextBatchBeforeApplying)
      try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S")], in: id)
      #expect(sheets.rows("S", in: id) == [["x"], ["b"]])
  }
  @Test func failAfterApplyingKeepsChanges() async throws {
      let (sheets, id) = spreadsheet()
      sheets.failNextBatchAfterApplying = true
      await #expect(throws: GatewayError.offline) { try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S")], in: id) }
      #expect(sheets.rows("S", in: id) == [["x"], ["b"]])
      #expect(sheets.writeBatchCount == 1)
      #expect(!sheets.failNextBatchAfterApplying)
  }
  @Test func oneBatchAcrossSheetsAndEmptyBatch() async throws {
      let (sheets, id) = spreadsheet()
      sheets.addTeacherSheet("U", rows: [], in: id)
      try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .writeRow([.text("y")], row: 0, sheet: "U")], in: id)
      #expect(sheets.writeBatches == [["S", "U"]])
      sheets.isOffline = true
      try await sheets.batchUpdate([], in: id)
      #expect(sheets.writeBatchCount == 1)
  }
  @Test func readColumnReadsOneColumn() async throws {
      let (sheets, id) = spreadsheet()
      sheets.addTeacherSheet("C", rows: [["ID", "x"], ["", "y"], [" a ", "z"], ["", "w"]], in: id)
      #expect(try await sheets.readColumn(0, sheet: "C", in: id) == ["ID", "", " a "])
      #expect(sheets.reads == ["C"])
  }
  ```
- [ ] **Step 2: Run** `…-only-testing:MobileAppTests/InMemorySpreadsheetTests -quiet`. Expected: the build fails (`batchUpdate`, `readColumn`, `writeBatches` and the new flags are missing).
- [ ] **Step 3: Implement** `SheetChange`, the two protocol methods and the fake. The fake's batch copies the target `FakeSpreadsheet`, applies every change to the copy with the existing `FakeSheet` operations (move the `writeCell` cell logic into a `FakeSheet` method shared with the per-call `writeCell`), and stores the copy only if every change succeeded. Every mutating request goes through one internal path: connect, the before-flag, apply, append to `writeBatches`, the after-flag. Do the renames in the four test files listed. Every read appends its sheet title to `reads`.
- [ ] **Step 4: Run** `…-only-testing:MobileAppTests -quiet`. Expected: all pass (104 tests).
- [ ] **Step 5: Write the failing ID tests** in `MobileAppTests/IDMatchingTests.swift` (`@MainActor struct IDMatchingTests`). `setUp()` connects a Subject with Students `["", "Shevchenko Taras", "21-1"]`, `["", "Antonenko Ivan", "21-2"]` and Works `["", "Lab 1", "Lab"]`, `["", "Coursework", "Individual"]`, `["", "Lab 2", "Lab"]`, then starts a pair on Lab 1. It returns `(world, subject, spreadsheet, shevchenko, lab1)`. In the Summary, Antonenko is row 3 and Shevchenko row 4, and the columns D…G are Lab 1, Lab 2, Lab Total and Coursework. The helper `retyped(_ id: UUID) -> CellContent` returns `.text("  \(id.uuidString.lowercased()) ")`.
  - `retypedStudentIDKeepsStudent`: set Students `A2` to `retyped(shevchenko.id)`, then record `writeBatchCount`, then `syncNow()`. Expect `students(subjectID:)` to have 2 entries and contain `shevchenko.id`, Students `A2` to still hold `retyped(shevchenko.id)`, and `writeBatchCount` to be unchanged.
  - `retypedSummaryRowIDKeepsRow`: set Summary `A4` to `retyped(shevchenko.id)` and `E4` to `.number(9)`, then `recordDefense(studentID: shevchenko.id, questions: [], grade: 7, note: "")`. Expect `D4 == .number(7)`, `E4 == .number(9)`, the Summary to have exactly 4 rows, and `A4` to still be retyped.
  - `retypedSummaryColumnIDKeepsColumn`: set Summary `D1` to `retyped(lab1.id)` and `D3` to `.number(9)`, then `syncNow()`. Expect `D3 == .number(9)`, Summary row 1 (0-based) `== ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab Total", "Coursework"]`, `F3 == .formula("=IFERROR(AVERAGE(D3:E3),\"\")")`, and `D1` to still be retyped.
- [ ] **Step 6: Run** `…-only-testing:MobileAppTests/IDMatchingTests -quiet`. Expected: all three fail. Pull claims a new ID for the padded cell, and the layout re-inserts the row and the column.
- [ ] **Step 7: Apply the rule** at every site listed under Files. `claimID`, the Questions ID and Work ID cells, and `rowIndex` use `UUID(sheetCell:)`. `SummaryLayout.cell` compares `UUID(sheetCell:)` of column A and of row 1. `SummaryModel.appColumns`, `appRows`, `columnIDs`, `rowIDs`, `labTotalColumn`, `labTotalFormula` and the refill's ID parsing all read markers through the rule, with `columnIDs`/`rowIDs` returning canonical `uuidString` or `"LAB_TOTAL"` (ruling 11). Every ID the app writes from a `UUID` uses `CellContent.id`: claims, upserts, and the Journal's Defense and Student IDs. Summary markers and row IDs are still strings here and switch to `.id` in Task 4, where they become `UUID` keys.
- [ ] **Step 8: Run** `…-only-testing:MobileAppTests -quiet`. Expected: all pass (107 tests).
- [ ] **Step 9: Commit**: `git add MobileApp/Core MobileAppTests && git commit -m "Read IDs by one rule and add the batched write call to the gateway"`

---

### Task 2: ID-keyed sheets on pull: decode and one claim batch

**Files:**
- Create: `MobileApp/Core/Sync/IDKeyedSheet.swift` (`SheetRow`, `IDKeyedSheet`, `IDClaims`)
- Create: `MobileApp/Core/Sync/ListSheets.swift` (`StudentsSheet`, `WorksSheet`, `QuestionsSheet` codecs)
- Modify: `MobileApp/Core/Sync/Pull.swift:22-122` (`pullLists` and its helpers; drop `dataRows`, `pullStudents/Works/Questions`, `claimID` and the private `Array.cell`)
- Test: `MobileAppTests/PullingListsTests.swift`

**Interfaces:**
- Consumes: Task 1 `UUID(sheetCell:)`, `CellContent.id`, `SheetChange`, `batchUpdate`.
- Produces:
  ```swift
  /// A data row of an ID-keyed sheet as read: its 0-based sheet row and displayed cells.
  struct SheetRow {
      let row: Int
      let cells: [String]
      func text(_ column: Int) -> String     // "" for a missing cell
      var id: UUID? { get }                  // column A by the ID rule
  }
  /// Students, Works, Questions or Journal of a connected Subject: data below `kind.headerRows`, the ID in column A.
  struct IDKeyedSheet {
      let kind: SheetKind
      let title: String                       // connection.title(of: kind)
      init(_ kind: SheetKind, in connection: SpreadsheetConnection)
      var firstDataRow: Int { get }           // kind.headerRows.count
      func dataRows(_ rows: [[String]]) -> [SheetRow]   // rows = the whole sheet as readRows returns it
  }
  /// The IDs of one pull of one sheet. A row keeps a usable ID that no earlier claimed row has; otherwise it gets a
  /// new one. `changes` writes back, in claim order, `[.id(id)] + (rewriting ?? [])` for every row with a new ID, and
  /// for every row with a non-nil `rewriting`.
  struct IDClaims {
      init(sheet: IDKeyedSheet)
      private(set) var changes: [SheetChange]
      mutating func claim(_ row: SheetRow, rewriting: [CellContent]? = nil) -> UUID
  }
  /// Columns: ID, Full Name, Group, Subgroup.
  enum StudentsSheet {
      static func decode(_ rows: [SheetRow], claims: inout IDClaims) -> [Student]
      static func cells(_ student: Student) -> [CellContent]   // [.id, .text(fullName), .text(group), subgroup or .empty]
  }
  /// Columns: ID, Name, Kind.
  enum WorksSheet {
      static func decode(_ rows: [SheetRow], claims: inout IDClaims) -> [Work]
      static func cells(_ work: Work) -> [CellContent]         // [.id, .text(name), .text(kind.rawValue)]
  }
  /// Columns: ID, Work ID, Text.
  enum QuestionsSheet {
      static func decode(_ rows: [SheetRow], works: [Work], claims: inout IDClaims) -> [PreparedQuestion]
      static func cells(_ question: PreparedQuestion) -> [CellContent]  // [.id, .id(workID), .text(text)]
  }
  ```
  `decode` keeps today's rules (Plan 1 rulings 12–13). A row is skipped without claiming when its Full Name, Name or Text is blank, when it is a second Individual Work, or when its Question names an unknown Work. A Question passes `rewriting: [.id(work.id)]` exactly when `UUID(sheetCell:)` of its Work cell is not `work.id` (ruling 5).

- [ ] **Step 1: Write the failing tests** in `PullingListsTests`:
  ```swift
  @Test func handAddedRowsGetTheirIDsInOneBatch() async throws {
      let world = try TestWorld()
      let (subject, spreadsheet) = try await world.connectedSubject()
      world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: world.sheet(.students), in: spreadsheet)
      world.sheets.teacherAppendRow(["", "Antonenko Ivan", "21-2"], sheet: world.sheet(.students), in: spreadsheet)
      world.sheets.teacherAppendRow(["", "Lab 1", "Lab"], sheet: world.sheet(.works), in: spreadsheet)
      world.sheets.teacherAppendRow(["", "lab 1", "What is a closure?"], sheet: world.sheet(.questions), in: spreadsheet)
      let before = world.sheets.writeBatchCount

      try await world.session.syncNow()

      let lists: Set<String> = ["Students", "Works", "Questions"]
      #expect(world.sheets.writeBatches.dropFirst(before).filter { !$0.isDisjoint(with: lists) } == [lists])
      let lab1 = try #require(world.session.works(subjectID: subject.id).first)
      #expect(world.sheets.rows(world.sheet(.questions), in: spreadsheet)[1][1] == lab1.id.uuidString)
  }
  @Test func failedIDBatchKeepsLists() async throws {
      let world = try TestWorld()
      let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Antonenko Ivan", "21-1"]])
      world.sheets.teacherAppendRow(["", "Bondar Oksana", "21-1"], sheet: world.sheet(.students), in: spreadsheet)
      world.sheets.teacherAppendRow(["", "Lab 1", "Lab"], sheet: world.sheet(.works), in: spreadsheet)
      world.sheets.failNextBatchBeforeApplying = true

      await #expect(throws: GatewayError.offline) { try await world.session.syncNow() }

      #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Antonenko Ivan"])
      #expect(world.session.works(subjectID: subject.id).isEmpty)
      #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet)[2][0] == "")
      try await world.session.syncNow()
      #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Antonenko Ivan", "Bondar Oksana"])
  }
  ```
- [ ] **Step 2: Run** `…-only-testing:MobileAppTests/PullingListsTests -quiet`. Expected: `handAddedRowsGetTheirIDsInOneBatch` fails because four separate requests touch the list sheets. `failedIDBatchKeepsLists` may already pass and stays as a guard.
- [ ] **Step 3: Implement** the types above, and rewrite `pullLists`. It reads Students, Works and Questions with `readRows` in that order and decodes each with its codec and its own `IDClaims`. Then it sends `students.changes + works.changes + questions.changes` as one `batchUpdate` if non-empty (ruling 3), and keeps the existing outbox guard, commit, pair rule and `reconcileSummary` call unchanged.
- [ ] **Step 4: Run** `…-only-testing:MobileAppTests -quiet`. Expected: all pass (109 tests).
- [ ] **Step 5: Commit**: `"Decode list sheets through ID-keyed sheet modules and claim IDs in one batch"`

---

### Task 3: Push runs across sheets: one ID-column read per sheet, one batch per run

**Files:**
- Modify: `MobileApp/Core/Sync/IDKeyedSheet.swift` (add `RowWrite` and `IDColumnPlan`)
- Modify: `MobileApp/Core/Sync/Push.swift:29-140` (run loop; `perform`, `upsertRow`, `deleteRow` and `rowIndex` give way to `pushRun` and `rowWrite`)
- Modify: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift`, `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (remove `appendRow`)
- Test: `MobileAppTests/DeviceFootprintTests.swift`, `MobileAppTests/ListEditingTests.swift`, `MobileAppTests/RecordingDefenseTests.swift`

**Interfaces:**
- Consumes: Task 2 `IDKeyedSheet`, `StudentsSheet.cells`, `WorksSheet.cells`, `QuestionsSheet.cells`; `journalRow(defenseID:in:)` (already ID first); Task 1 `readColumn`, `batchUpdate`.
- Produces:
  ```swift
  /// One row an ID-keyed sheet's push brings to the sheet.
  enum RowWrite: Equatable {
      case upsert(id: UUID, cells: [CellContent])   // cells[0] is .id(id)
      case delete(id: UUID)
  }
  /// The ID column of one ID-keyed sheet as the changes planned so far leave it.
  struct IDColumnPlan {
      init(_ sheet: IDKeyedSheet, idColumn: [String])   // idColumn as readColumn returns it
      /// The changes that make `write`; later calls see the rows earlier ones inserted or deleted.
      mutating func changes(for write: RowWrite) -> [SheetChange]
  }
  extension OutboxOperation {
      /// The sheet the operation writes to: Students, Works, Questions (upsert/delete), Journal (upsert/delete) or Summary.
      var sheet: SheetKind { get }
  }
  extension TeacherSession {
      static let maxRunLength = 200
  }
  ```
  `IDColumnPlan` keeps a local copy of the ID column and updates it after every change, because the tests do not determine the placement. Every change names the sheet's `title`:
  ```swift
  var column = idColumn.map(UUID.init(sheetCell:))       // row i of the sheet; nil for a blank or non-ID cell
  func row(of id: UUID) -> Int? { column.indices.dropFirst(sheet.firstDataRow).first { column[$0] == id } }
  // .upsert(id, cells): found → [.writeRow(cells, row: r)]
  //                     not found → r = max(column.count, firstDataRow); [.insert(.rows, at: r), .writeRow(cells, row: r)];
  //                                 pad column with nil up to r, then column.insert(id, at: r)      (ruling 2)
  // .delete(id):        found → [.delete(.rows, at: r)]; column.remove(at: r)      not found → nothing
  ```
  Push loop (replaces the per-operation loop; ruling 10):
  - `nextRun(_ subjectID: UUID) -> (connection: SpreadsheetConnection, candidates: [OutboxOperation])?` returns the first `maxRunLength` operations of the outbox, stopping before the first `refreshSummaryCell`. If the outbox starts with a `refreshSummaryCell`, the candidates are that one operation, and today's `refreshSummaryCell` function performs it until Task 5.
  - Before a run that has an operation with `needsSummaryLayout`, lay out again when `summaryLists` differ from `laidOutFor`. Today's lay-out-at-start rule stays until Task 5.
  - `pushRun(_ candidates: [OutboxOperation], subjectID: UUID, connection: SpreadsheetConnection) async throws -> [OutboxOperation]` sends one batch and returns the run it sent. The run-end rule is not determined by the tests:
    ```swift
    var plans: [SheetKind: IDColumnPlan] = [:]
    for kind in SheetKind.allCases where kind != .summary && candidates.contains(where: { $0.sheet == kind }) {
        let sheet = IDKeyedSheet(kind, in: connection)
        plans[kind] = IDColumnPlan(sheet, idColumn: try await gateway.readColumn(0, sheet: sheet.title, in: connection.spreadsheetID))
    }
    let state = try subjectState(subjectID)            // as it is after the reads
    var changes: [SheetChange] = [], built = 0
    for operation in candidates {
        do {
            if let write = try rowWrite(for: operation, in: state) { changes += plans[operation.sheet]!.changes(for: write) }
        } catch {
            if built == 0 { throw error }            // ruling 6
            break
        }
        built += 1
    }
    if !changes.isEmpty { try await gateway.batchUpdate(changes, in: connection.spreadsheetID) }
    return Array(candidates.prefix(built))
    ```
  - `rowWrite(for: OutboxOperation, in: SubjectState) throws -> RowWrite?` returns nil for an upsert whose item is gone, which drops it. It throws today's `unknownStudent`/`unknownWork` for a Journal row that cannot be built.
  - After the run succeeds, remove exactly it:
    ```swift
    commit { copy in
        guard let index = copy.subjects.firstIndex(where: { $0.subject.id == subjectID }),
              copy.subjects[index].outbox.starts(with: run) else { return }
        copy.subjects[index].outbox.removeFirst(run.count)
    }
    ```

- [ ] **Step 1: Write the failing tests:**
  - `DeviceFootprintTests.deletingDefenseRewritesJournalInOneBatch`:
    ```swift
    let s = try await setUp()
    let first = try await s.record(grade: 4)
    s.world.setToday("2026-09-22"); try await s.record(grade: 5)
    s.world.setToday("2026-09-29"); try await s.record(grade: 6)
    let before = s.sheets.writeBatchCount
    try await s.session.deleteDefense(id: first.id)
    #expect(s.sheets.writeBatches.dropFirst(before).filter { $0.contains("Journal") }.count == 1)
    #expect(s.journal.dropFirst().map { $0[7] } == ["1", "2"])
    #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    ```
  - `DeviceFootprintTests.defenseWithNewQuestionWritesQuestionAndJournalTogether` (the Setup's `record` types "Question 1", new to Lab 1):
    ```swift
    let s = try await setUp()
    let before = s.sheets.writeBatchCount
    try await s.record(grade: 7)
    let touched = s.sheets.writeBatches.dropFirst(before).filter { $0.contains("Questions") || $0.contains("Journal") }
    #expect(touched.count == 1)
    #expect(touched.first?.isSuperset(of: ["Questions", "Journal"]) == true)
    ```
  - `ListEditingTests.importedStudentsGoInOneBatch`: on `connectedSubject()`, record `before`, then `importStudents(fullNames: "Bondar Oksana\nMelnyk Petro\nShevchenko Taras", group: "21-1", subgroup: nil)`. Expect exactly 1 batch after `before` to contain `"Students"`, and the Students rows after the header, column 0, to be `added.map(\.id.uuidString)`.
  - `ListEditingTests.backlogOver200OperationsIsSplitIntoRuns` (Review Focus 5):
    ```swift
    let world = try TestWorld()
    let (subject, spreadsheet) = try await world.connectedSubject()
    world.sheets.isOffline = true
    let names = (1...250).map { "Student\($0) Taras" }.joined(separator: "\n")
    let added = try await world.session.importStudents(subjectID: subject.id, fullNames: names, group: "21-1", subgroup: nil)
    world.sheets.isOffline = false
    let before = world.sheets.writeBatchCount
    try await world.session.syncNow()
    #expect(world.sheets.writeBatches.dropFirst(before).filter { $0.contains("Students") }.count == 2)
    #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).dropFirst().map { $0[0] } == added.map(\.id.uuidString))
    #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    ```
  - `ListEditingTests.questionAddedAndRemovedOfflineLeavesNothing`: use `connectedSubject(works: [["", "Lab 1", "lab"]])`. Go offline, `addPreparedQuestion(text: "What is a closure?")`, then `removePreparedQuestion` it, then go online and record `before`, then `syncNow()`. Expect the Questions sheet to have 1 row (the header), no batch after `before` to contain `"Questions"`, and `hasPendingChanges == false`.
  - `RecordingDefenseTests.newJournalRowLeavesTeachersRowsAlone` (Review Focus 1):
    ```swift
    let f = try await fixture()
    f.world.sheets.teacherAppendRow(["", "", "", "Checked on paper"], sheet: f.world.sheet(.journal), in: f.spreadsheet)
    let defense = try await f.session.recordDefense(studentID: f.student.id, questions: [], grade: 5, note: "")
    #expect(f.journal.dropFirst().map(\.first) == [defense.id.uuidString, ""])
    #expect(f.journal.last == ["", "", "", "Checked on paper"])
    ```
- [ ] **Step 2: Run** the six tests, e.g. `…-only-testing:MobileAppTests/DeviceFootprintTests/deletingDefenseRewritesJournalInOneBatch() -quiet`. Expected failures:
  - the delete test: 3 Journal batches;
  - the question-and-Journal test: 2 batches;
  - the import test: 3 Students batches;
  - the backlog test: 250 Students batches;
  - the Journal test: row order.

  `questionAddedAndRemovedOfflineLeavesNothing` may already pass and stays as a guard.
- [ ] **Step 3: Implement** the interfaces above and remove `appendRow` from the protocol and the fake.
- [ ] **Step 4: Run** `…-only-testing:MobileAppTests -quiet`. Expected: all pass (115 tests), including `pushBeforePull`, `retriedPushDoesNotDuplicate`, `retriedDefensePushDoesNotDuplicate`, `editFindsJournalRowWhoseIDTheTeacherRetyped` and the concurrency tests.
- [ ] **Step 5: Commit**: `"Push runs of up to 200 operations across ID-keyed sheets as one batch"`

---

### Task 4: The Summary module: one read, one planned batch for the layout

**Files:**
- Create: `MobileApp/Core/Sync/SummarySheet.swift` (`SummarySheet`, `SummaryColumnKey`, the private `SummaryTarget` and `SummaryModel` moved from `SummaryReconcile.swift`, `TeacherSession.summarySheet(subjectID:connection:)`)
- Delete: `MobileApp/Core/Sync/SummaryReconcile.swift` (move `OutboxOperation.needsSummaryLayout` to `Push.swift`)
- Modify: `MobileApp/Core/Domain/SummaryLayout.swift:3-55` (generic steps)
- Modify: `MobileApp/Core/Sync/Pull.swift` (`reconcileSummary` becomes `summarySheet(…).layOutChanges()` sent as one batch), `MobileApp/Core/Sync/Push.swift` (one `SummarySheet` per push; `layOutSummary` and `SummaryLists` go into the module)
- Modify: `MobileApp/Core/Session/TeacherSession+Defenses.swift:133-142` (`summaryCell` moves into `SummarySheet.workCell`)
- Modify: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift`, `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (remove `updateRow`, `insert`, `delete`, `move`)
- Modify: `MobileAppTests/Support/TestWorld.swift:86-104` (extract the reference lists)
- Test: `MobileAppTests/DeviceFootprintTests.swift`, `MobileAppTests/SummaryLayoutTests.swift`

**Interfaces:**
- Consumes: Task 1 `UUID(sheetCell:)`, `CellContent.id`, `SheetChange`, `batchUpdate`; `readContents`; Task 3 `nextRun`, `pushRun`.
- Produces:
  ```swift
  enum LayoutStep<ID: Hashable>: Equatable {
      case delete(at: Int), insert(id: ID, at: Int), move(from: Int, to: Int)
      func apply<Element>(to items: inout [Element], inserting make: (ID) -> Element)
  }
  extension SummaryLayout { static func steps<ID: Hashable>(current: [ID], target: [ID]) -> [LayoutStep<ID>] }  // same algorithm
  /// What row 1 of an app Summary column holds.
  enum SummaryColumnKey: Hashable { case work(UUID), labTotal }
  /// The Summary sheet of one connected Subject (design notes, decision 3). Reads the sheet at most once and never
  /// writes: it plans changes against its model, which it updates as if they were applied (ruling 7).
  struct SummarySheet {
      let connection: SpreadsheetConnection
      init(gateway: any SubjectSpreadsheetGateway, connection: SpreadsheetConnection, timeZone: TimeZone,
           currentState: @escaping () -> SubjectState?)
      /// The changes that bring the block into step with the current Students and Works, in order; [] when nothing
      /// differs, when the lists equal those of its last plan, or when `currentState()` is nil. Reads the sheet if it has
      /// no model yet. Throws `summaryLayoutDamaged` when the header rows are not where the app put them.
      mutating func layOutChanges() async throws -> [SheetChange]
      /// A Student's Work cell from the Defenses on the phone: latest value and the note of every Defense; nil with none.
      static func workCell(studentID: UUID, workID: UUID, in state: SubjectState, timeZone: TimeZone) -> (value: CellContent, note: String)?
  }
  extension TeacherSession {
      /// `currentState` gives the Subject's state only while it is still connected to `connection`.
      func summarySheet(subjectID: UUID, connection: SpreadsheetConnection) -> SummarySheet
  }
  extension ReferenceDataSet {   // test support
      static func teacherRows() -> (students: [[String]], works: [[String]], questions: [[String]])
  }
  ```
  The model's app column keys come from row 1. `UUID(sheetCell:)` gives `.work`, the trimmed text `LAB_TOTAL` gives `.labTotal`, and anything else is the teacher's. Its row IDs are `UUID(sheetCell:)` of column A from row 3. `layOutChanges()` plans the steps the tests do not order, returning them in exactly the order today's `reconcileSummary` makes its calls, so each change sees the sheet as the ones before it left it. Every change names the Summary sheet:
  1. If the read is empty: `.writeRow` of each `SheetKind.summary.headerRows` row at rows 0 and 1. Otherwise run the unchanged header guard.
  2. For each column step, through `model.sheetStep`:
     - a delete or a move becomes `.delete(.columns, at:)` or `.move(.columns, from:to:)`;
     - an insert at `c` becomes `.insert(.columns, at: c)`, then `.writeCell(marker, note: .keep, whiteBackground: false, row: 0, column: c)`, where the marker is `.id(workID)` or `.text("LAB_TOTAL")`;
     - after an inserted Lab Total column comes its formula for every app row;
     - after an inserted Work column comes the refill of each staying Student's cell, `.writeCell(value, note: .set(note), whiteBackground: false, …)`.
  3. For each row step, likewise with `.rows`. An insert at `r` is followed by `.writeRow([.id(studentID), Full Name, Group, .empty…, Lab Total formula], row: r)` and the refill of that row's app Work cells.
  4. The content updates: row-2 headers, Full Name and Group of each app row, and outdated app Lab Total formulas, each as `.writeCell(_, note: .keep, whiteBackground: false, …)`.

  Push makes its module the first time it lays out (at the start when the outbox holds an operation that needs layout, as today), and makes it again if a run's connection differs from `summary.connection`. In this task push still sends the layout changes as their own batch before the run, and Summary operations still run one at a time the old way. Task 5 moves both into the run's batch.

- [ ] **Step 1: Write the failing tests.** First move the list rows `buildReferenceDataSet` builds today (`TestWorld.swift:87-104`) into `ReferenceDataSet.teacherRows()` and use it there.
  - `DeviceFootprintTests.firstPullOfReferenceListsSendsTwoBatches`:
    ```swift
    let world = try TestWorld()
    let (_, spreadsheet) = try await world.connectedSubject()
    let lists = ReferenceDataSet.teacherRows()
    for row in lists.students { world.sheets.teacherAppendRow(row, sheet: world.sheet(.students), in: spreadsheet) }
    for row in lists.works { world.sheets.teacherAppendRow(row, sheet: world.sheet(.works), in: spreadsheet) }
    for row in lists.questions { world.sheets.teacherAppendRow(row, sheet: world.sheet(.questions), in: spreadsheet) }
    let reads = world.sheets.readCount, batches = world.sheets.writeBatchCount

    try await world.session.syncNow()

    #expect(world.sheets.writeBatchCount - batches <= 2)
    #expect(world.sheets.readCount - reads <= 4)
    let summary = world.sheets.rows(world.sheet(.summary), in: spreadsheet)
    #expect(summary.count == 502)
    #expect(summary[1] == ["", "Full Name", "Group"] + (1...29).map { "Lab \($0)" } + ["Lab Total", "Coursework"])
    let settled = world.sheets.writeBatchCount
    try await world.session.syncNow()
    #expect(world.sheets.writeBatchCount == settled)
    ```
  - `SummaryLayoutTests.failedLayoutBatchLeavesSummaryAsItWas`:
    ```swift
    let s = try await setUp()
    let before = s.summaryRows()
    s.sheets.failNextBatchBeforeApplying = true
    let lab3 = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
    #expect(s.summaryRows() == before)
    #expect(s.session.hasPendingChanges(subjectID: s.subject.id))
    try await s.session.syncNow()
    #expect(s.summaryRows()[0].filter { $0 == lab3.id.uuidString }.count == 1)
    #expect(s.summaryRows()[1] == ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab 3", "Lab Total", "Coursework"])
    ```
  - `SummaryLayoutTests.copiedSummaryRowIsLeftAlone`:
    ```swift
    let s = try await setUp()
    s.sheets.teacherAppendRow([try s.studentID("Antonenko Ivan"), "Antonenko Ivan", "21-2"], sheet: s.summary, in: s.spreadsheet)
    let before = s.summaryRows()
    let batches = s.sheets.writeBatchCount
    try await s.session.syncNow()
    #expect(s.summaryRows() == before)
    #expect(s.sheets.writeBatchCount == batches)
    ```
- [ ] **Step 2: Run** `…-only-testing:MobileAppTests/DeviceFootprintTests/firstPullOfReferenceListsSendsTwoBatches() -quiet`. Expected: fail, with about 1,000 write batches. The two `SummaryLayoutTests` may already pass; they guard the rewrite (Review Focus 3, 4).
- [ ] **Step 3: Implement** the interfaces above. Pull and push send `layOutChanges()` with `batchUpdate` when it is non-empty (ruling 7). Remove `updateRow`, `insert`, `delete` and `move` from the protocol and the fake's gateway section; `FakeSheet` keeps its operations. Push's old `refreshSummaryCell` calls `SummarySheet.workCell(…, timeZone: timeZone)` until Task 5.
- [ ] **Step 4: Run** `…-only-testing:MobileAppTests -quiet`. Expected: all pass (118 tests), including all of `SummaryLayoutTests`, `SummaryCellTests`, `IDMatchingTests` and `PerformanceTests`.
- [ ] **Step 5: Commit**: `"Lay out the Summary through one module with one read and one batch"`

---

### Task 5: Summary layout and cell refreshes in the run's batch

**Files:**
- Modify: `MobileApp/Core/Sync/SummarySheet.swift` (add `cellChanges`; `workCell` becomes a private instance method)
- Modify: `MobileApp/Core/Sync/Push.swift` (runs take Summary operations; layout changes open the run's batch; delete `refreshSummaryCell`, `laidOutFor` and the lay-out-at-start rule)
- Modify: `MobileApp/Core/Domain/SummaryLayout.swift` (delete `cell(studentID:workID:in:)`)
- Modify: `MobileApp/Core/Gateway/SubjectSpreadsheetGateway.swift`, `MobileApp/Core/Gateway/InMemorySubjectSpreadsheet.swift` (remove `writeCell`)
- Test: `MobileAppTests/DeviceFootprintTests.swift:149-171`, `MobileAppTests/OfflineSyncTests.swift`

**Interfaces:**
- Consumes: Task 4 `SummarySheet.layOutChanges()`, `TeacherSession.summarySheet(subjectID:connection:)`; Task 3 `nextRun`, `pushRun`, `IDColumnPlan`, `maxRunLength`.
- Produces:
  ```swift
  extension SummarySheet {
      /// The change that writes a Student's Work cell from `state`'s Defenses: value, the note of every Defense and a
      /// white background; with no Defense left, `.empty`, `.clear` and the background left as it is. Updates the
      /// model. [] when the Student's row or the Work's column is not in the Summary. Call only after
      /// `layOutChanges()` in the same push, since it needs the model.
      mutating func cellChanges(studentID: UUID, workID: UUID, in state: SubjectState) -> [SheetChange]
  }
  ```
  The cell lookup is the first app row whose ID is the Student's and the first app column whose key is `.work(workID)`.

  Push after this task:
  - `nextRun` returns the first `maxRunLength` operations of any sheet.
  - When the candidates contain an operation with `needsSummaryLayout`, `pushRun` makes or reuses the push's `SummarySheet` and calls `layOutChanges()` first. That reads the Summary only the first time in the push and returns [] when the lists are unchanged. The ID-column reads come after it.
  - A `refreshSummaryCell` builds `cellChanges(studentID:workID:in: state)` from the same state as the rows.
  - The batch is the layout changes followed by the operations' changes in outbox order (ruling 12).

  After this task the protocol is `createSpreadsheet`, `url`, `sheetTitles`, `addSheet`, `readRows`, `readContents`, `readColumn` and `batchUpdate`.

- [ ] **Step 1: Write the failing tests:**
  - In `DeviceFootprintTests`, replace `savingDefenseReadsAsOftenForAnyNumberOfStudents` with `savingDefenseCostsAsManyRequestsForAnyNumberOfStudents`. Its helper `requestsForOneDefense(studentCount:) -> (reads: Int, writeBatches: Int)` measures both counts around the same `recordDefense`. One Summary read and one Journal ID-column read make one batch:
    ```swift
    let small = try await requestsForOneDefense(studentCount: 10)
    let large = try await requestsForOneDefense(studentCount: 100)
    #expect(large.reads == small.reads)
    #expect(large.writeBatches == small.writeBatches)
    #expect(small.reads <= 2)
    #expect(small.writeBatches <= 1)
    ```
  - `DeviceFootprintTests.syncingThirtyOfflineDefensesSendsAtMostThreeBatches`:
    ```swift
    let s = try await setUp()
    try await s.record(grade: 5)                 // online: adds the Prepared Question "Question 1"
    s.sheets.isOffline = true
    for k in 0..<30 {
        s.world.now = s.world.now.addingTimeInterval(60)
        try await s.record(grade: k % 10 + 1)
    }
    s.sheets.isOffline = false
    let reads = s.sheets.readCount, batches = s.sheets.writeBatchCount

    try await s.session.syncNow()

    // Push: Summary and Journal ID column; pull: three lists and Summary.
    #expect(s.sheets.writeBatchCount - batches <= 3)
    #expect(s.sheets.readCount - reads <= 6)
    #expect(s.journal.dropFirst().count == 31)
    #expect(s.sheets.cell(s.world.sheet(.summary), "D4", in: s.spreadsheet).content == .number(10))
    #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    ```
  - `OfflineSyncTests.pushedSummaryCellsReadSummaryOnce`:
    ```swift
    let s = try await setUp()
    s.sheets.isOffline = true
    try await s.record(s.shevchenko, grade: 7)
    try await s.record(s.antonenko, grade: 8)
    s.sheets.isOffline = false
    let before = s.sheets.reads.count
    try await s.session.syncNow()
    // One read for the push, one for the pull's layout.
    #expect(s.sheets.reads.dropFirst(before).filter { $0 == s.world.sheet(.summary) }.count == 2)
    #expect(s.cell("D4").content == .number(7))
    #expect(s.cell("D3").content == .number(8))
    #expect(!s.pending)
    ```
  - `OfflineSyncTests.defenseOfStudentAddedOfflineFillsNewRow` (Review Focus 2):
    ```swift
    let s = try await setUp()
    s.sheets.isOffline = true
    let kovalenko = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kovalenko Olha", group: "21-1", subgroup: nil)
    try await s.record(kovalenko, grade: 9)
    s.sheets.isOffline = false
    try await s.session.syncNow()
    // Summary rows: Antonenko 3, Kovalenko 4, Shevchenko 5.
    #expect(s.cell("A4").content == .text(kovalenko.id.uuidString))
    #expect(s.cell("D4").content == .number(9))
    #expect(s.cell("D4").background == .white)
    #expect(s.cell("D5").content == .empty)
    ```
- [ ] **Step 2: Run** `…-only-testing:MobileAppTests/DeviceFootprintTests -quiet` and `…-only-testing:MobileAppTests/OfflineSyncTests -quiet`. Expected failures:
  - the thirty-Defense test: about 60 batches;
  - the one-Defense test: 3 reads and 2 batches;
  - `pushedSummaryCellsReadSummaryOnce`: 4 Summary reads.

  `defenseOfStudentAddedOfflineFillsNewRow` may already pass and stays as a guard.
- [ ] **Step 3: Implement** `cellChanges` and the push changes above. Delete the old refresh path, `SummaryLayout.cell` and `writeCell`.
- [ ] **Step 4: Run** `…-only-testing:MobileAppTests -quiet`. Expected: all pass (121 tests), including `retriedDefensePushDoesNotDuplicate`, `lostInsertResponseLeavesNoDuplicates` and `failedLayoutBatchLeavesSummaryAsItWas`. `grep -rn "gateway\.\(updateRow\|appendRow\|insert\|delete\|move\|writeCell\)\|SummaryLayout\.cell\|UUID(uuidString" MobileApp | grep -v SheetID.swift` prints nothing (the rule itself is the only `UUID(uuidString:)`).
- [ ] **Step 5: Commit**: `"Send Summary layout and cell refreshes in the push run's batch and remove the per-call gateway writes"`
