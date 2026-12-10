import Foundation
import Testing
@testable import MobileApp

/// Questions the teacher types into the Questions sheet: those the app can use are loaded, the others are reported
/// with their row and the reason.
@MainActor
struct QuestionImportTests {
    /// A Subject connected to a new spreadsheet with the Work "Lab 1", pulled.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let lab1: Work
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var questionsSheet: String { world.sheet(.questions) }

        func teacherTypes(_ row: [String]) {
            sheets.teacherAppendRow(row, sheet: questionsSheet, in: spreadsheet)
        }

        var questions: [String] {
            session.preparedQuestions(subjectID: subject.id, workID: lab1.id).map(\.text)
        }

        var skipped: [SkippedQuestionRow] {
            session.skippedQuestionRows(subjectID: subject.id)
        }

        func questionsRow(_ row: Int) -> [String] {
            sheets.rows(questionsSheet, in: spreadsheet)[row]
        }
    }

    private func setUp(sleep: ((Duration) async throws -> Void)? = nil) async throws -> Setup {
        let world = try sleep.map { try TestWorld(sleep: $0) } ?? TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(works: [["", "Lab 1", "Lab"]])
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet, lab1: lab1)
    }

    @Test func questionTypedUnderTheWorkHeaderIsReported() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "What is a closure?", ""])
        try await s.session.syncNow()
        #expect(s.questions == [])
        #expect(s.skipped == [.init(rowNumber: 2, reason: .noText)])
    }

    @Test func workTypedWithOtherCaseAndSpacesLoads() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "  lab   1 ", "What is a closure?"])
        try await s.session.syncNow()
        #expect(s.questions == ["What is a closure?"])
        #expect(s.questionsRow(1)[1] == s.lab1.id.uuidString)
        #expect(s.skipped == [])
    }

    @Test func workThatIsNoWorkIsReported() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "L1", "What is a closure?"])
        try await s.session.syncNow()
        #expect(s.questions == [])
        #expect(s.skipped == [.init(rowNumber: 2, reason: .unknownWork("L1"))])
    }

    @Test func questionWithoutWorkIsReported() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "", "What is REST?"])
        try await s.session.syncNow()
        #expect(s.skipped == [.init(rowNumber: 2, reason: .noWork)])
    }

    @Test func questionOfARemovedWorkIsReported() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "Lab 1", "What is a closure?"])
        try await s.session.syncNow()
        #expect(s.questions == ["What is a closure?"])

        // Works sheet: header, Lab 1.
        s.sheets.teacherDeleteRow(at: 1, sheet: s.world.sheet(.works), in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(s.session.works(subjectID: s.subject.id) == [])
        #expect(s.skipped == [.init(rowNumber: 2, reason: .removedWork)])
    }

    @Test func clearedQuestionRowIsNotReported() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "Lab 1", "What is a closure?"])
        try await s.session.syncNow()
        let id = s.questionsRow(1)[0]

        s.sheets.teacherSetRow([id, "", ""], at: 1, sheet: s.questionsSheet, in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(s.questions == [])
        #expect(s.skipped == [])
    }

    @Test func skippedRowsAreReplacedByTheNextPull() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "L1", "What is a closure?"])
        try await s.session.syncNow()
        #expect(s.skipped == [.init(rowNumber: 2, reason: .unknownWork("L1"))])

        s.sheets.teacherSetRow(["", "Lab 1", "What is a closure?"], at: 1, sheet: s.questionsSheet, in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(s.skipped == [])
        #expect(s.questions == ["What is a closure?"])
    }

    @Test func questionTypedWithinFiveMinutesLoadsOnDemand() async throws {
        let sleeper = ManualSleeper()
        let s = try await setUp(sleep: { try await sleeper.sleep(for: $0) })
        s.teacherTypes(["", "Lab 1", "What is a closure?"])
        s.world.now = s.world.now.addingTimeInterval(2 * 60)
        s.session.appBecameActive()
        await yieldUntil { !s.session.isSyncLoopRunning || sleeper.isWaiting }
        #expect(s.questions == [])

        // The Load action of the Prepared Questions screen.
        try await s.session.refreshSubject(s.subject.id)

        #expect(s.questions == ["What is a closure?"])
    }

    @Test func questionsHeaderReadsWork() async throws {
        let s = try await setUp()
        #expect(s.questionsRow(0) == ["ID", "Work", "Text"])
    }

    @Test func oldQuestionsHeaderIsRewritten() async throws {
        let s = try await setUp()
        s.sheets.teacherSetRow(["ID", "Work ID", "Text"], at: 0, sheet: s.questionsSheet, in: s.spreadsheet)
        try await s.session.syncNow()
        #expect(s.questionsRow(0) == ["ID", "Work", "Text"])
    }

    @Test func skippedRowsGoWithTheSubject() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "L1", "What is a closure?"])
        try await s.session.syncNow()
        #expect(s.skipped.count == 1)

        try s.session.disconnect(subjectID: s.subject.id)

        #expect(s.skipped == [])
    }

    @Test func skippedRowsGoWithTheRemovedSubject() async throws {
        let s = try await setUp()
        s.teacherTypes(["", "L1", "What is a closure?"])
        try await s.session.syncNow()
        #expect(s.skipped.count == 1)

        try s.session.removeSubject(subjectID: s.subject.id)

        #expect(s.skipped == [])
    }
}
