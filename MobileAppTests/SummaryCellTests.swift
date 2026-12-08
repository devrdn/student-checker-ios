import Foundation
import Testing
@testable import MobileApp

@MainActor
struct SummaryCellTests {
    /// A Subject with Students Shevchenko (Summary row 4) and Antonenko (row 3) and Works Lab 1 (column D),
    /// Coursework and Lab 2; Lab 1 has the Prepared Question "What is a closure?" and a pair is taken on Lab 1.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let shevchenko: Student
        let antonenko: Student
        let lab1: Work
        let closure: PreparedQuestion
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var summary: String { world.sheet(.summary) }
        var journal: [[String]] { sheets.rows(world.sheet(.journal), in: spreadsheet) }

        func cell(_ a1: String) -> FakeCell { sheets.cell(summary, a1, in: spreadsheet) }

        func setCell(_ a1: String, _ content: CellContent? = nil, background: CellBackground? = nil) {
            if let content { sheets.teacherSetCell(content, a1, sheet: summary, in: spreadsheet) }
            if let background { sheets.teacherSetBackground(background, a1, sheet: summary, in: spreadsheet) }
        }

        @discardableResult
        func record(_ student: Student, _ questions: [AskedQuestionInput] = [], grade: Int? = nil, note: String = "") async throws -> DefenseRecord {
            try await session.recordDefense(studentID: student.id, questions: questions, grade: grade, note: note)
        }

        func closure(_ result: AnswerResult) -> AskedQuestionInput {
            AskedQuestionInput(source: .prepared(closure.id), result: result)
        }

        func typed(_ text: String, _ result: AnswerResult) -> AskedQuestionInput {
            AskedQuestionInput(source: .typed(text), result: result)
        }
    }

    private func setUp() async throws -> Setup {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]
        )
        let session = world.session
        let students = session.students(subjectID: subject.id)
        let shevchenko = try #require(students.first { $0.fullName == "Shevchenko Taras" })
        let antonenko = try #require(students.first { $0.fullName == "Antonenko Ivan" })
        let lab1 = try #require(session.works(subjectID: subject.id).first { $0.name == "Lab 1" })
        let closure = try await session.addPreparedQuestion(subjectID: subject.id, workID: lab1.id, text: "What is a closure?")
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet, shevchenko: shevchenko, antonenko: antonenko, lab1: lab1, closure: closure)
    }

    // MARK: Value

    @Test func gradeWins() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, [s.closure(.notAnswered)], grade: 7)
        await s.session.waitForPushes()
        #expect(s.cell("D4").content == .number(7))
    }

    @Test func statusesShowAnsweredOverAsked() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, [s.closure(.answered), s.typed("Explain ARC", .answered), s.typed("Explain GCD", .half)])
        await s.session.waitForPushes()
        #expect(s.cell("D4").content == .text("2.5/3"))
    }

    @Test func scoresShowRoundedAverage() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, [s.closure(.answered), s.typed("Explain ARC", .half), s.typed("Explain GCD", .score(8))])
        await s.session.waitForPushes()
        #expect(s.cell("D4").content == .number(8))
    }

    @Test func noQuestionsShowsZeroOverZero() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko)
        await s.session.waitForPushes()
        #expect(s.cell("D4").content == .text("0/0"))
    }

    @Test func noDefenseCellEmpty() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, grade: 7)
        await s.session.waitForPushes()
        #expect(s.cell("D3").content == .empty)
        #expect(s.cell("D3").note == nil)
    }

    @Test func latestDefenseDecidesValueAndNoteListsAll() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, [s.closure(.notAnswered)], note: "Revise closures")
        s.world.setToday("2026-09-22")
        try await s.record(s.shevchenko, [s.closure(.answered), s.typed("Explain ARC", .half)], grade: 7)
        await s.session.waitForPushes()

        #expect(s.cell("D4").content == .number(7))
        #expect(s.cell("D4").note == """
            Date: 2026-09-22
            Attempt: 2
            Grade: 7
            Questions:
            • What is a closure? — answered
            • Explain ARC — half
            ----------
            Date: 2026-09-15
            Attempt: 1
            Answered: 0/1
            Questions:
            • What is a closure? — not answered
            Comments:
            • Revise closures
            """)
    }

    @Test func manyDefensesOfOneCellSyncedTogetherWriteItOnce() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, grade: 5)
        await s.session.waitForPushes()
        s.sheets.isOffline = true
        for grade in 1...30 { try await s.record(s.shevchenko, grade: grade % 10 + 1) }
        await s.session.waitForPushes()
        s.sheets.isOffline = false
        let batches = s.sheets.writeBatchCount

        try await s.session.push(subjectID: s.subject.id)

        #expect(s.sheets.writeBatchCount == batches + 1)
        #expect(s.cell("D4").content == .number(1))
        #expect(s.cell("D4").note?.components(separatedBy: "----------").count == 31)
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func refreshStaysPendingWhenSubjectIsDisconnectedDuringPush() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record(s.shevchenko, grade: 6)
        await s.session.waitForPushes()
        s.sheets.isOffline = false

        let push = Task { try? await s.session.push(subjectID: s.subject.id) }
        await Task.yield()
        try s.session.disconnect(subjectID: s.subject.id)
        await push.value

        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 1)
        #expect(s.cell("D4").content == .empty)
    }

    // MARK: The teacher's cells

    @Test func newDefenseTurnsCellWhiteAndKeepsOtherFormatting() async throws {
        let s = try await setUp()
        s.setCell("D4", .number(9), background: .custom("green"))
        s.sheets.teacherSetOtherFormatting("bold", "D4", sheet: s.summary, in: s.spreadsheet)

        try await s.record(s.shevchenko, grade: 6)
        await s.session.waitForPushes()

        #expect(s.cell("D4").background == .white)
        #expect(s.cell("D4").otherFormatting == "bold")
        #expect(s.cell("D4").content == .number(6))
    }

    @Test func otherStudentsDefenseLeavesFinalGradeAlone() async throws {
        let s = try await setUp()
        s.setCell("D4", .number(9), background: .custom("green"))

        try await s.record(s.antonenko, grade: 6)
        await s.session.waitForPushes()

        #expect(s.cell("D4").content == .number(9))
        #expect(s.cell("D4").background == .custom("green"))
    }

    // MARK: Editing and deleting

    @Test func editRewritesCellAndJournalRow() async throws {
        let s = try await setUp()
        let defense = try await s.record(s.shevchenko, grade: 5)
        await s.session.waitForPushes()
        s.setCell("D4", background: .custom("green"))

        let edited = try await s.session.updateDefense(id: defense.id, questions: [], grade: 8, note: "")
        await s.session.waitForPushes()

        #expect(edited.grade == 8)
        #expect(s.cell("D4").content == .number(8))
        #expect(s.cell("D4").background == .white)
        #expect(s.cell("D4").note?.contains("Grade: 8") == true)
        #expect(s.journal.dropFirst().count == 1)
        #expect(s.journal[1][8] == "8")
    }

    @Test func deleteOnlyDefenseClearsCellKeepsColour() async throws {
        let s = try await setUp()
        let defense = try await s.record(s.shevchenko, grade: 5)
        await s.session.waitForPushes()
        s.setCell("D4", background: .custom("green"))

        try await s.session.deleteDefense(id: defense.id)
        await s.session.waitForPushes()

        #expect(s.cell("D4").content == .empty)
        #expect(s.cell("D4").note == nil)
        #expect(s.cell("D4").background == .custom("green"))
        #expect(s.journal.dropFirst().isEmpty)
    }

    @Test func deleteRenumbersAttempts() async throws {
        let s = try await setUp()
        let first = try await s.record(s.shevchenko, grade: 4)
        s.world.setToday("2026-09-22")
        try await s.record(s.shevchenko, grade: 5)
        s.world.setToday("2026-09-29")
        try await s.record(s.shevchenko, grade: 6)

        try await s.session.deleteDefense(id: first.id)
        await s.session.waitForPushes()

        #expect(s.session.previousDefenses(studentID: s.shevchenko.id, workID: s.lab1.id).map(\.attempt) == [1, 2])
        #expect(s.journal.dropFirst().map { $0[7] } == ["1", "2"])
        #expect(s.cell("D4").note?.hasPrefix("Date: 2026-09-29\nAttempt: 2\n") == true)
    }

    @Test func unknownDefenseFails() async throws {
        let s = try await setUp()
        let session = s.session
        await #expect(throws: TeacherSessionError.unknownDefense) {
            try await session.updateDefense(id: UUID(), questions: [], grade: 5, note: "")
        }
        await #expect(throws: TeacherSessionError.unknownDefense) {
            try await session.deleteDefense(id: UUID())
        }
    }

    @Test func editValidatesLikeRecording() async throws {
        let s = try await setUp()
        let session = s.session
        let id = try await s.record(s.shevchenko, grade: 5).id
        await #expect(throws: TeacherSessionError.invalidGrade) { try await session.updateDefense(id: id, questions: [], grade: 11, note: "") }
        await #expect(throws: TeacherSessionError.invalidScore) {
            try await session.updateDefense(id: id, questions: [s.typed("Q", .score(0))], grade: nil, note: "")
        }
        await #expect(throws: TeacherSessionError.unknownQuestion) {
            try await session.updateDefense(id: id, questions: [AskedQuestionInput(source: .prepared(UUID()), result: .answered)], grade: nil, note: "")
        }

        session.endPair()
        _ = try await session.updateDefense(id: id, questions: [s.typed("Explain ARC", .answered)], grade: nil, note: "")
        await session.waitForPushes()
        #expect(session.preparedQuestions(subjectID: s.subject.id, workID: s.lab1.id).map(\.text) == ["What is a closure?", "Explain ARC"])
        #expect(s.cell("D4").content == .text("1/1"))
    }

    // MARK: Students removed and restored

    @Test func removedStudentKeepsJournal() async throws {
        let s = try await setUp()
        try await removeShevchenkoAfterDefense(s)

        #expect(s.sheets.rows(s.summary, in: s.spreadsheet).dropFirst(2).map { $0[1] } == ["Antonenko Ivan"])
        #expect(s.journal.dropFirst().count == 1)
    }

    @Test func restoredStudentRowIsRefilled() async throws {
        let s = try await setUp()
        try await removeShevchenkoAfterDefense(s)

        s.sheets.teacherAppendRow([s.shevchenko.id.uuidString, "Shevchenko Taras", "21-1"], sheet: s.world.sheet(.students), in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(s.cell("A4").content == .text(s.shevchenko.id.uuidString))
        #expect(s.cell("D4").content == .number(7))
        let note = try #require(s.cell("D4").note)
        #expect(note.hasPrefix("Date: 2026-09-15\nAttempt: 1\nGrade: 7"))
        #expect(!note.contains("----------"))
        #expect(s.cell("D4").background == .none)
    }

    // MARK: Works removed and restored

    @Test func restoredWorkColumnIsRefilled() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, grade: 7)
        await s.session.waitForPushes()
        let works = s.world.sheet(.works)
        // Works sheet: header, Lab 1, Coursework, Lab 2.
        s.sheets.teacherDeleteRow(at: 1, sheet: works, in: s.spreadsheet)
        try await s.session.syncNow()
        #expect(s.cell("D2").content == .text("Lab 2"))

        s.sheets.teacherInsertRow(at: 1, sheet: works, in: s.spreadsheet)
        s.sheets.teacherSetRow([s.lab1.id.uuidString, "Lab 1", "Lab"], at: 1, sheet: works, in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(s.cell("D1").content == .text(s.lab1.id.uuidString))
        #expect(s.cell("D4").content == .number(7))
        let note = try #require(s.cell("D4").note)
        #expect(note.hasPrefix("Date: 2026-09-15\nAttempt: 1\nGrade: 7"))
        #expect(s.cell("D4").background == .none)
        #expect(s.cell("D3").content == .empty)
        #expect(s.cell("D3").note == nil)
    }

    /// Shevchenko defends Lab 1 with grade 7, then the teacher deletes his Students row and syncs.
    private func removeShevchenkoAfterDefense(_ s: Setup) async throws {
        try await s.record(s.shevchenko, grade: 7)
        await s.session.waitForPushes()
        // Students sheet: header, Shevchenko, Antonenko.
        s.sheets.teacherDeleteRow(at: 1, sheet: s.world.sheet(.students), in: s.spreadsheet)
        try await s.session.syncNow()
    }
}
