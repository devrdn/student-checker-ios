import Foundation
import Testing
@testable import MobileApp

@MainActor
struct RemovingStudentTests {
    /// Petrov Ivan and Shevchenko Taras (21-1); Lab 1. Petrov has one Defense of Lab 1, synced.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let petrov: Student
        let shevchenko: Student
        let lab1: Work
        let defense: DefenseRecord
        var session: TeacherSession { world.session }

        func rows(_ kind: SheetKind) -> [[String]] {
            world.sheets.rows(world.sheet(kind), in: spreadsheet)
        }

        /// The sheet has a row whose first cell is the ID.
        func hasRow(_ kind: SheetKind, id: UUID) -> Bool {
            rows(kind).contains { $0.first == id.uuidString }
        }

        /// The Group sheet of 21-1 has a row whose first cell is the ID.
        func hasGroupSheetRow(id: UUID) -> Bool {
            world.sheets.rows(world.groupSheet("21-1"), in: spreadsheet).contains { $0.first == id.uuidString }
        }

        func remove(_ student: Student) async throws {
            try await session.removeStudent(subjectID: subject.id, studentID: student.id)
        }

        var removedStudents: [Student] { session.removedStudents(subjectID: subject.id) }

        func isListed(_ student: Student) -> Bool {
            session.students(subjectID: subject.id).contains { $0.id == student.id }
        }
    }

    private func setUp(store: any WorkingCopyStore = InMemoryWorkingCopyStore()) async throws -> Setup {
        let world = try TestWorld(store: store)
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Petrov Ivan", "21-1"], ["", "Shevchenko Taras", "21-1"]],
            works: [["", "Lab 1", "Lab"]]
        )
        let session = world.session
        let petrov = try #require(session.students(subjectID: subject.id).first { $0.fullName == "Petrov Ivan" })
        let shevchenko = try #require(session.students(subjectID: subject.id).first { $0.fullName == "Shevchenko Taras" })
        let lab1 = try #require(session.works(subjectID: subject.id).first)
        let defense = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: petrov.id, questions: [],
                                                      grade: 8, note: "")
        await session.waitForPushes()
        #expect(session.pendingChangeCount(subjectID: subject.id) == 0)
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet, petrov: petrov, shevchenko: shevchenko, lab1: lab1,
                     defense: defense)
    }

    private func temporaryStore() throws -> FileWorkingCopyStore {
        FileWorkingCopyStore(url: try TestWorld.makeTemporaryDirectory().appendingPathComponent("working-copy.json"))
    }

    // MARK: Removing in the app

    @Test func removingAStudentDeletesTheirRowsAndKeepsTheJournal() async throws {
        let s = try await setUp()
        #expect(s.hasRow(.students, id: s.petrov.id))
        #expect(s.hasGroupSheetRow(id: s.petrov.id))

        try await s.remove(s.petrov)
        await s.session.waitForPushes()

        #expect(!s.hasRow(.students, id: s.petrov.id))
        #expect(!s.hasGroupSheetRow(id: s.petrov.id))
        #expect(s.hasRow(.students, id: s.shevchenko.id))
        #expect(s.hasGroupSheetRow(id: s.shevchenko.id))
        #expect(s.hasRow(.journal, id: s.defense.id))
        #expect(!s.isListed(s.petrov))
        #expect(!s.session.roster(subjectID: s.subject.id, choice: nil, query: "").contains { $0.student.id == s.petrov.id })
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 0)
    }

    @Test func removedStudentKeepsTheirName() async throws {
        let s = try await setUp()

        try await s.remove(s.petrov)
        await s.session.waitForPushes()

        #expect(s.removedStudents == [Student(id: s.petrov.id, fullName: "Petrov Ivan", group: "21-1", subgroup: nil)])
        let record = try #require(s.session.studentDefenses(subjectID: s.subject.id, studentID: s.petrov.id).first?.defenses.first)
        #expect(record.id == s.defense.id)
        #expect(record.studentName == "Petrov Ivan")
        #expect(!record.isStudentListed)
    }

    @Test func removingAStudentWithPendingChangesIsRefused() async throws {
        let s = try await setUp()
        s.world.sheets.isOffline = true
        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: s.lab1.id, studentID: s.petrov.id, questions: [], grade: 9, note: "")
        await s.session.waitForPushes()
        let pending = s.session.pendingChangeCount(subjectID: s.subject.id)

        await #expect(throws: TeacherSessionError.studentHasPendingChanges) {
            try await s.remove(s.petrov)
        }

        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == pending)
        #expect(s.isListed(s.petrov))
        #expect(s.removedStudents.isEmpty)
    }

    @Test func removingAStudentOfADisconnectedSubjectIsRefused() async throws {
        let s = try await setUp()
        try s.session.disconnect(subjectID: s.subject.id)

        await #expect(throws: TeacherSessionError.notConnected) {
            try await s.remove(s.petrov)
        }

        #expect(s.isListed(s.petrov))
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 0)
    }

    // MARK: Removed Students' names

    @Test func removedStudentIsForgottenWithTheirLastDefense() async throws {
        let s = try await setUp()
        try await s.remove(s.petrov)
        await s.session.waitForPushes()

        try await s.session.deleteDefense(id: s.defense.id)
        await s.session.waitForPushes()

        #expect(s.removedStudents.isEmpty)
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 0)
    }

    @Test func removedStudentWithoutDefensesIsNotKept() async throws {
        let s = try await setUp()

        try await s.remove(s.shevchenko)
        await s.session.waitForPushes()

        #expect(!s.isListed(s.shevchenko))
        #expect(s.removedStudents.isEmpty)
    }

    @Test func studentRemovedByHandKeepsTheirName() async throws {
        let s = try await setUp()
        let row = try #require(s.rows(.students).firstIndex { $0.first == s.petrov.id.uuidString })
        s.world.sheets.teacherDeleteRow(at: row, sheet: s.world.sheet(.students), in: s.spreadsheet)

        try await s.session.syncNow()

        #expect(!s.isListed(s.petrov))
        #expect(s.removedStudents == [s.petrov])
    }

    @Test func studentBackInTheSpreadsheetIsListedAgain() async throws {
        let s = try await setUp()
        let row = try #require(s.rows(.students).firstIndex { $0.first == s.petrov.id.uuidString })
        s.world.sheets.teacherDeleteRow(at: row, sheet: s.world.sheet(.students), in: s.spreadsheet)
        try await s.session.syncNow()

        s.world.sheets.teacherAppendRow([s.petrov.id.uuidString, "Petrov Ivan", "21-1"], sheet: s.world.sheet(.students), in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(s.isListed(s.petrov))
        #expect(s.removedStudents.isEmpty)
    }

    // MARK: Offline

    @Test func removalOfflineReachesTheSheetAfterARestart() async throws {
        let s = try await setUp(store: try temporaryStore())
        s.world.sheets.isOffline = true

        try await s.remove(s.petrov)
        await s.session.waitForPushes()
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 1)

        try await s.world.restart()
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 1)
        #expect(s.removedStudents == [s.petrov])
        s.world.sheets.isOffline = false
        try await s.session.syncNow()

        #expect(!s.hasRow(.students, id: s.petrov.id))
        #expect(!s.hasGroupSheetRow(id: s.petrov.id))
        #expect(s.hasRow(.journal, id: s.defense.id))
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 0)
    }
}
