import Foundation
import Testing
@testable import MobileApp

/// The working copy is rewritten only when it changed, and once per change the teacher makes.
@MainActor
@Suite struct WorkingCopySavesTests {
    /// A store in memory that counts the copies it was handed.
    @MainActor private final class CountingStore: WorkingCopyStore {
        private(set) var saves = 0
        private var saved: WorkingCopy?

        func load() throws -> WorkingCopy? { saved }

        func save(_ copy: WorkingCopy) {
            saves += 1
            saved = copy
        }

        func flush() async throws {}
    }

    @MainActor private struct Setup {
        let world: TestWorld
        let store: CountingStore
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let student: Student
        let work: Work
        var session: TeacherSession { world.session }
        var journalRows: [[String]] { Array(world.sheets.rows(world.sheet(.journal), in: spreadsheet).dropFirst()) }

        func record() async throws {
            _ = try await session.recordDefense(subjectID: subject.id, workID: work.id, studentID: student.id, questions: [], grade: 7, note: "")
            await session.waitForPushes()
        }
    }

    private func setUp() async throws -> Setup {
        let store = CountingStore()
        let world = try TestWorld(store: store)
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let student = try #require(world.session.students(subjectID: subject.id).first)
        let work = try #require(world.session.works(subjectID: subject.id).first)
        return Setup(world: world, store: store, subject: subject, spreadsheet: spreadsheet, student: student, work: work)
    }

    @Test func pullThatChangesNothingSavesNothing() async throws {
        let s = try await setUp()
        let saves = s.store.saves

        try await s.session.syncNow()

        #expect(s.store.saves == saves)
        #expect(s.session.students(subjectID: s.subject.id) == [s.student])
    }

    @Test func pullThatChangesTheListsSaves() async throws {
        let s = try await setUp()
        s.world.sheets.teacherAppendRow(["", "Antonenko Ivan", "21-1"], sheet: s.world.sheet(.students), in: s.spreadsheet)
        let saves = s.store.saves

        try await s.session.syncNow()

        #expect(s.store.saves == saves + 1)
        #expect(s.session.students(subjectID: s.subject.id).count == 2)
    }

    @Test func defenseSavedOnlineIsWrittenOnce() async throws {
        let s = try await setUp()
        let saves = s.store.saves

        try await s.record()

        #expect(s.journalRows.count == 1)
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
        #expect(s.store.saves == saves + 1)
    }

    @Test func pushedChangesAreSavedOnTheWayToTheBackground() async throws {
        let s = try await setUp()
        try await s.record()

        s.session.appWentToBackground()
        try await s.world.restart()

        #expect(!s.world.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func pushedChangesLostInACrashAreSentAgainWithoutDuplicates() async throws {
        let s = try await setUp()
        try await s.record()

        // Quit without going to the background first: the outbox as saved still holds the pushed Defense.
        try await s.world.restart()
        try await s.world.session.syncNow()

        #expect(s.journalRows.count == 1)
        #expect(!s.world.session.hasPendingChanges(subjectID: s.subject.id))
    }
}
