import Foundation
import Testing
@testable import MobileApp

@MainActor
struct OfflineSyncTests {
    /// The Subject as in Task 7: Shevchenko (21-1, row 3 of its Group sheet) and Antonenko (21-2, row 3 of its
    /// Group sheet); Lab 1 (column C),
    /// Coursework, Lab 2; Defenses are recorded on Lab 1.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let shevchenko: Student
        let antonenko: Student
        let lab1: Work
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var journal: [[String]] { sheets.rows(world.sheet(.journal), in: spreadsheet) }
        var pending: Bool { world.session.hasPendingChanges(subjectID: subject.id) }
        func cell(_ a1: String, group: String = "21-1") -> FakeCell { sheets.cell(world.groupSheet(group), a1, in: spreadsheet) }

        @discardableResult
        func record(_ student: Student, _ questions: [AskedQuestionInput] = [], grade: Int? = nil) async throws -> DefenseRecord {
            try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: student.id, questions: questions, grade: grade, note: "")
        }
    }

    private func setUp(store: any WorkingCopyStore = InMemoryWorkingCopyStore()) async throws -> Setup {
        let world = try TestWorld(store: store)
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]
        )
        let students = world.session.students(subjectID: subject.id)
        let shevchenko = try #require(students.first { $0.fullName == "Shevchenko Taras" })
        let antonenko = try #require(students.first { $0.fullName == "Antonenko Ivan" })
        let lab1 = try #require(world.session.works(subjectID: subject.id).first { $0.name == "Lab 1" })
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet, shevchenko: shevchenko, antonenko: antonenko, lab1: lab1)
    }

    private func answers(_ results: AnswerResult...) -> [AskedQuestionInput] {
        results.enumerated().map { AskedQuestionInput(source: .typed("Question \($0.offset + 1)"), result: $0.element) }
    }

    private func temporaryStore() -> FileWorkingCopyStore {
        FileWorkingCopyStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("working-copy.json"))
    }

    @Test func specScenarioOfflineThenSync() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        let writesBefore = s.sheets.writeBatchCount
        try await s.record(s.shevchenko, answers(.answered, .answered, .half))
        await s.session.waitForPushes()

        #expect(s.journal.count == 1)
        #expect(s.sheets.writeBatchCount == writesBefore)
        #expect(s.pending)

        s.sheets.isOffline = false
        try await s.session.syncNow()

        #expect(s.journal.count == 2)
        #expect(s.cell("C3").content == .text("2.5/3"))
        #expect(s.cell("C3").background == .white)
        let note = try #require(s.cell("C3").note)
        #expect(!note.contains("----------"))
        #expect(!s.pending)
    }

    @Test func pendingSurvivesRestart() async throws {
        let s = try await setUp(store: temporaryStore())
        s.sheets.isOffline = true
        let defense = try await s.record(s.shevchenko, answers(.answered))
        await s.session.waitForPushes()
        try await s.world.restart()

        let session = s.world.session
        #expect(session.previousDefenses(subjectID: s.subject.id, studentID: s.shevchenko.id, workID: s.lab1.id).map(\.id) == [defense.id])
        #expect(session.hasPendingChanges(subjectID: s.subject.id))

        s.sheets.isOffline = false
        try await session.syncNow()
        #expect(s.journal.dropFirst().contains { $0.first == defense.id.uuidString })
    }

    @Test func retriedDefensePushDoesNotDuplicate() async throws {
        let s = try await setUp()
        s.sheets.failNextBatchAfterApplying = true
        let defense = try await s.record(s.shevchenko, [], grade: 5)
        await s.session.waitForPushes()
        try await s.session.syncNow()

        let rows = s.journal.dropFirst()
        #expect(rows.count == 1)
        #expect(rows.first?.first == defense.id.uuidString)
        let note = try #require(s.cell("C3").note)
        #expect(!note.contains("----------"))
        #expect(!s.pending)
    }

    @Test func pushedSummaryCellsReadSummaryOnce() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record(s.shevchenko, grade: 7)
        try await s.record(s.antonenko, grade: 8)
        await s.session.waitForPushes()
        s.sheets.isOffline = false
        let before = s.sheets.reads.count
        try await s.session.syncNow()
        // One read for the push, one for the pull's layout.
        let groupSheets = [s.world.groupSheet("21-1"), s.world.groupSheet("21-2")].joined(separator: ", ")
        #expect(s.sheets.reads.dropFirst(before).filter { $0 == groupSheets }.count == 2)
        #expect(s.cell("C3").content == .number(7))
        #expect(s.cell("C3", group: "21-2").content == .number(8))
        #expect(!s.pending)
    }

    @Test func defenseOfStudentAddedOfflineFillsNewRow() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        let kovalenko = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kovalenko Olha", group: "21-1", subgroup: nil)
        try await s.record(kovalenko, grade: 9)
        await s.session.waitForPushes()
        s.sheets.isOffline = false
        try await s.session.syncNow()
        // Rows of 21-1: Kovalenko 3, Shevchenko 4.
        #expect(s.cell("A3").content == .text(kovalenko.id.uuidString))
        #expect(s.cell("C3").content == .number(9))
        #expect(s.cell("C3").background == .white)
        #expect(s.cell("C4").content == .empty)
    }

    @Test func syncNowOfflineThrows() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record(s.shevchenko, answers(.answered))
        await s.session.waitForPushes()
        let pendingBefore = s.session.pendingChangeCount(subjectID: s.subject.id)

        await #expect(throws: GatewayError.offline) { try await s.session.syncNow() }
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == pendingBefore)
        #expect(s.pending)
    }

    @Test func offlineEditAndDeleteSettle() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        let a = try await s.record(s.shevchenko, answers(.answered), grade: 4)
        let b = try await s.record(s.shevchenko, answers(.half))
        _ = try await s.session.updateDefense(id: a.id, questions: a.askedQuestions.map {
            AskedQuestionInput(source: .typed($0.text), result: $0.result)
        }, grade: 6, note: "")
        try await s.session.deleteDefense(id: b.id)
        await s.session.waitForPushes()

        s.sheets.isOffline = false
        try await s.session.syncNow()

        let rows = Array(s.journal.dropFirst())
        #expect(rows.count == 1)
        #expect(rows.first?.first == a.id.uuidString)
        #expect(rows.first?[7] == "1")
        #expect(rows.first?[8] == "6")
        #expect(s.cell("C3").content == .number(6))
        #expect(!s.pending)
    }

    @Test func editFindsJournalRowWhoseIDTheTeacherRetyped() async throws {
        let s = try await setUp()
        let defense = try await s.record(s.shevchenko, grade: 5)
        await s.session.waitForPushes()
        let journal = s.world.sheet(.journal)
        s.sheets.teacherSetCell(.text(" \(defense.id.uuidString.lowercased()) "), "A2", sheet: journal, in: s.spreadsheet)

        _ = try await s.session.updateDefense(id: defense.id, questions: [], grade: 8, note: "")
        await s.session.waitForPushes()

        #expect(s.journal.dropFirst().map { [$0[0], $0[8]] } == [[defense.id.uuidString, "8"]])
        #expect(!s.pending)
    }

    @Test func concurrentRecordsBothSurvive() async throws {
        let s = try await setUp()
        async let a = s.record(s.shevchenko, answers(.answered))
        async let b = s.record(s.antonenko, answers(.half))
        _ = try await (a, b)
        await s.session.waitForPushes()

        let recorded = [s.shevchenko, s.antonenko].flatMap {
            s.session.studentDefenses(subjectID: s.subject.id, studentID: $0.id).flatMap(\.defenses)
        }
        #expect(recorded.count == 2)
        #expect(s.journal.count == 3)
        #expect(!s.pending)
    }
}
