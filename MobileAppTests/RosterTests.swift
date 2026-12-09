import Foundation
import Testing
@testable import MobileApp

@MainActor
struct RosterTests {
    /// Antonenko Ivan (21-1, Subgroup 21-1/1), Shevchenko Taras (21-1), Bondar Olha (21-2); Lab 1, Coursework
    /// (Individual) and Lab 2, in that sheet order.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let shevchenko: Student
        let lab1: Work
        let lab2: Work
        var session: TeacherSession { world.session }

        @discardableResult
        func record(_ student: Student, _ work: Work, _ questions: [AskedQuestionInput] = [], grade: Int? = nil) async throws -> DefenseRecord {
            try await session.recordDefense(subjectID: subject.id, workID: work.id, studentID: student.id, questions: questions, grade: grade, note: "")
        }

        func roster(_ group: String?, _ subgroup: String? = nil, query: String = "") -> [RosterRow] {
            session.roster(subjectID: subject.id, choice: group.map { GroupChoice(group: $0, subgroup: subgroup) }, query: query)
        }
    }

    private func setUp() async throws -> Setup {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Antonenko Ivan", "21-1", "21-1/1"], ["", "Shevchenko Taras", "21-1"], ["", "Bondar Olha", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]
        )
        let session = world.session
        let shevchenko = try #require(session.students(subjectID: subject.id).first { $0.fullName == "Shevchenko Taras" })
        let lab1 = try #require(session.works(subjectID: subject.id).first { $0.name == "Lab 1" })
        let lab2 = try #require(session.works(subjectID: subject.id).first { $0.name == "Lab 2" })
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet, shevchenko: shevchenko, lab1: lab1, lab2: lab2)
    }

    private func answers(_ results: AnswerResult...) -> [AskedQuestionInput] {
        results.enumerated().map { AskedQuestionInput(source: .typed("Question \($0.offset + 1)"), result: $0.element) }
    }

    // MARK: Roster

    @Test func rosterShowsEveryWorkOfTheGroupsStudents() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, s.lab1, grade: 8)
        try await s.record(s.shevchenko, s.lab1, answers(.answered, .half))
        await s.session.waitForPushes()

        let rows = s.roster("21-1")

        #expect(rows.map(\.student.fullName) == ["Antonenko Ivan", "Shevchenko Taras"])
        let marks = try #require(rows.first { $0.student.id == s.shevchenko.id }?.marks)
        #expect(marks.map(\.work.name) == ["Lab 1", "Lab 2", "Coursework"])
        let lab1 = try #require(marks.first { $0.work.id == s.lab1.id })
        #expect(lab1.value == "1.5/2")
        #expect(!lab1.isGrade)
        #expect(lab1.attempts == 2)
        let lab2 = try #require(marks.first { $0.work.id == s.lab2.id })
        #expect(lab2.value == nil)
        #expect(lab2.attempts == 0)
    }

    @Test func gradeMarkIsAGrade() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, s.lab1, grade: 7)
        await s.session.waitForPushes()

        let mark = try #require(s.roster("21-1").first { $0.student.id == s.shevchenko.id }?.marks.first { $0.work.id == s.lab1.id })

        #expect(mark.value == "7")
        #expect(mark.isGrade)
        #expect(mark.attempts == 1)
    }

    @Test func rosterOfASubgroupListsOnlyIt() async throws {
        let s = try await setUp()
        #expect(s.roster("21-1", "21-1/1").map(\.student.fullName) == ["Antonenko Ivan"])
    }

    @Test func rosterSearchSpansTheSubjectGroupFirst() async throws {
        let s = try await setUp()
        #expect(s.roster("21-2", query: "o").map(\.student.fullName) == ["Bondar Olha", "Antonenko Ivan", "Shevchenko Taras"])
    }

    @Test func rosterMarksStudentsWithPendingChanges() async throws {
        let s = try await setUp()
        s.world.sheets.isOffline = true
        try await s.record(s.shevchenko, s.lab1, grade: 8)
        await s.session.waitForPushes()

        #expect(s.roster(nil).filter(\.hasPendingChanges).map(\.student.fullName) == ["Shevchenko Taras"])

        s.world.sheets.isOffline = false
        try await s.session.syncNow()

        #expect(s.roster(nil).map(\.student.fullName) == ["Antonenko Ivan", "Bondar Olha", "Shevchenko Taras"])
        #expect(s.roster(nil).filter(\.hasPendingChanges).isEmpty)
    }

    @Test func groupChoicesListGroupsThenTheirSubgroups() async throws {
        let s = try await setUp()
        #expect(s.session.groupChoices(subjectID: s.subject.id) == [
            GroupChoice(group: "21-1", subgroup: nil), GroupChoice(group: "21-1", subgroup: "21-1/1"), GroupChoice(group: "21-2", subgroup: nil),
        ])
    }

    // MARK: A Student's Defenses

    @Test func studentDefensesListEveryAttemptByWork() async throws {
        let s = try await setUp()
        try await s.record(s.shevchenko, s.lab2, grade: 6)
        try await s.record(s.shevchenko, s.lab1, grade: 8)
        try await s.record(s.shevchenko, s.lab1, grade: 9)
        await s.session.waitForPushes()

        let byWork = s.session.studentDefenses(subjectID: s.subject.id, studentID: s.shevchenko.id)

        #expect(byWork.map { $0.work?.name } == ["Lab 1", "Lab 2", "Coursework"])
        #expect(byWork[0].defenses.map(\.attempt) == [1, 2])
        #expect(byWork[0].defenses.map(\.value) == ["8", "9"])
        #expect(byWork[1].defenses.map(\.value) == ["6"])
        #expect(byWork[2].defenses == [])
    }

    @Test func defensesOfARemovedWorkComeLast() async throws {
        let s = try await setUp()
        let defense = try await s.record(s.shevchenko, s.lab2, grade: 6)
        await s.session.waitForPushes()
        let lab2Row = try #require(s.world.sheets.rows(s.world.sheet(.works), in: s.spreadsheet).firstIndex { $0.count > 1 && $0[1] == "Lab 2" })
        s.world.sheets.teacherDeleteRow(at: lab2Row, sheet: s.world.sheet(.works), in: s.spreadsheet)

        try await s.session.syncNow()

        let byWork = s.session.studentDefenses(subjectID: s.subject.id, studentID: s.shevchenko.id)
        #expect(byWork.map { $0.work?.name } == ["Lab 1", "Coursework", nil])
        let removed = try #require(byWork.last)
        #expect(removed.workID == s.lab2.id)
        #expect(removed.defenses.map(\.id) == [defense.id])
    }
}
