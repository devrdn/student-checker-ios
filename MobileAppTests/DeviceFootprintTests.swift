import Foundation
import Testing
@testable import MobileApp

@MainActor
struct DeviceFootprintTests {
    /// The Subject as in Task 7: Shevchenko (21-1) and Antonenko (21-2); Lab 1, Coursework, Lab 2; a pair on Lab 1
    /// for group 21-1.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let shevchenko: Student
        let lab1: Work
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var journal: [[String]] { sheets.rows(world.sheet(.journal), in: spreadsheet) }

        @discardableResult
        func record(grade: Int? = nil) async throws -> DefenseRecord {
            try await session.recordDefense(studentID: shevchenko.id, questions: [AskedQuestionInput(source: .typed("Question 1"), result: .answered)], grade: grade, note: "")
        }
    }

    private func setUp(store: any WorkingCopyStore = InMemoryWorkingCopyStore()) async throws -> Setup {
        let world = try TestWorld(store: store)
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]
        )
        let shevchenko = try #require(world.session.students(subjectID: subject.id).first { $0.fullName == "Shevchenko Taras" })
        let lab1 = try #require(world.session.works(subjectID: subject.id).first { $0.name == "Lab 1" })
        try world.session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet, shevchenko: shevchenko, lab1: lab1)
    }

    private func fileStore() throws -> FileWorkingCopyStore {
        FileWorkingCopyStore(url: try TestWorld.makeTemporaryDirectory().appendingPathComponent("working-copy.json"))
    }

    // MARK: Removing a Subject

    @Test func removeSubjectLeavesSpreadsheet() async throws {
        let s = try await setUp()
        let defense = try await s.record(grade: 7)
        try await s.session.syncNow()
        let writesBefore = s.sheets.writeCount

        try s.session.removeSubject(subjectID: s.subject.id)

        #expect(s.session.subjects.isEmpty)
        #expect(s.session.pair == nil)
        #expect(s.journal.count == 2)
        #expect(s.journal[1].first == defense.id.uuidString)
        #expect(s.sheets.writeCount == writesBefore)
    }

    @Test func removeWithPendingChangesNeedsConfirmation() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()

        #expect(throws: TeacherSessionError.hasPendingChanges) {
            try s.session.removeSubject(subjectID: s.subject.id)
        }
        #expect(s.session.subjects.map(\.id) == [s.subject.id])

        try s.session.removeSubject(subjectID: s.subject.id, discardingPendingChanges: true)
        #expect(s.session.subjects.isEmpty)
    }

    @Test func removedSubjectStaysRemovedAfterRestart() async throws {
        let s = try await setUp(store: fileStore())
        try s.session.removeSubject(subjectID: s.subject.id)

        try await s.world.restart()

        #expect(s.world.session.subjects.isEmpty)
    }

    // MARK: Automatic cleanup

    @Test func housekeepingCleansTemporaryFilesOncePerDay() async throws {
        let s = try await setUp()
        let temporary = try TestWorld.makeTemporaryDirectory()
        let caches = try TestWorld.makeTemporaryDirectory()
        for directory in [temporary, caches] {
            try Data("leftover".utf8).write(to: directory.appendingPathComponent("leftover.tmp"))
            let folder = directory.appendingPathComponent("folder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("inside".utf8).write(to: folder.appendingPathComponent("inside.tmp"))
        }

        await s.session.performHousekeepingIfDue(temporaryDirectory: temporary, cachesDirectory: caches)
        #expect(try contents(of: temporary).isEmpty)
        #expect(try contents(of: caches).isEmpty)

        try Data("again".utf8).write(to: temporary.appendingPathComponent("again.tmp"))
        await s.session.performHousekeepingIfDue(temporaryDirectory: temporary, cachesDirectory: caches)
        #expect(try contents(of: temporary) == ["again.tmp"])

        s.world.setToday("2026-09-16")
        await s.session.performHousekeepingIfDue(temporaryDirectory: temporary, cachesDirectory: caches)
        #expect(try contents(of: temporary).isEmpty)
    }

    @Test func housekeepingKeepsDefenses() async throws {
        let s = try await setUp(store: fileStore())
        let first = try await s.record(grade: 4)
        let second = try await s.record(grade: 8)

        await s.session.performHousekeepingIfDue(temporaryDirectory: try TestWorld.makeTemporaryDirectory(), cachesDirectory: try TestWorld.makeTemporaryDirectory())
        try await s.world.restart()

        let previous = s.world.session.previousDefenses(studentID: s.shevchenko.id, workID: s.lab1.id)
        #expect(previous.map(\.id) == [first.id, second.id])
    }

    // MARK: Saving in the background

    @Test func saveDoesNotLoseLatestState() async throws {
        let s = try await setUp(store: fileStore())
        var recorded: [UUID] = []
        for grade in 1...20 {
            recorded.append(try await s.record(grade: grade % 10 + 1).id)
        }

        try await s.world.restart()

        let previous = s.world.session.previousDefenses(studentID: s.shevchenko.id, workID: s.lab1.id)
        #expect(previous.map(\.id) == recorded)
    }

    private func contents(of directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }
}
