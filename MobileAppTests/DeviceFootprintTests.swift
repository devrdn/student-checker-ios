import Foundation
import Testing
@testable import MobileApp

@MainActor
struct DeviceFootprintTests {
    /// The Subject as in Task 7: Shevchenko (21-1) and Antonenko (21-2); Lab 1, Coursework, Lab 2;
    /// Defenses are recorded on Lab 1.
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
            try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: shevchenko.id, questions: [AskedQuestionInput(source: .typed("Question 1"), result: .answered)], grade: grade, note: "")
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
        let writesBefore = s.sheets.writeBatchCount

        try s.session.removeSubject(subjectID: s.subject.id)

        #expect(s.session.subjects.isEmpty)
        #expect(s.journal.count == 2)
        #expect(s.journal[1].first == defense.id.uuidString)
        #expect(s.sheets.writeBatchCount == writesBefore)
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

    @Test func housekeepingRunsWhenClockWentBackwards() async throws {
        let s = try await setUp()
        let temporary = try TestWorld.makeTemporaryDirectory()
        let caches = try TestWorld.makeTemporaryDirectory()
        await s.session.performHousekeepingIfDue(temporaryDirectory: temporary, cachesDirectory: caches)

        s.world.setToday("2026-09-10")
        try Data("leftover".utf8).write(to: temporary.appendingPathComponent("leftover.tmp"))
        await s.session.performHousekeepingIfDue(temporaryDirectory: temporary, cachesDirectory: caches)

        #expect(try contents(of: temporary).isEmpty)
    }

    @Test func housekeepingKeepsDefenses() async throws {
        let s = try await setUp(store: fileStore())
        let first = try await s.record(grade: 4)
        let second = try await s.record(grade: 8)

        await s.session.performHousekeepingIfDue(temporaryDirectory: try TestWorld.makeTemporaryDirectory(), cachesDirectory: try TestWorld.makeTemporaryDirectory())
        try await s.world.restart()

        let previous = s.world.session.previousDefenses(subjectID: s.subject.id, studentID: s.shevchenko.id, workID: s.lab1.id)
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

        let previous = s.world.session.previousDefenses(subjectID: s.subject.id, studentID: s.shevchenko.id, workID: s.lab1.id)
        #expect(previous.map(\.id) == recorded)
    }

    // MARK: Requests

    @Test func savingDefenseCostsAsManyRequestsForAnyNumberOfStudents() async throws {
        // One read of the Group sheets and one Journal ID-column read make one batch.
        let small = try await requestsForOneDefense(studentCount: 10)
        let large = try await requestsForOneDefense(studentCount: 100)
        #expect(large.reads == small.reads)
        #expect(large.writeBatches == small.writeBatches)
        #expect(small.reads <= 2)
        #expect(small.writeBatches <= 1)
    }

    @Test func syncingThirtyOfflineDefensesSendsAtMostThreeBatches() async throws {
        let s = try await setUp()
        try await s.record(grade: 5)                 // online: adds the Prepared Question "Question 1"
        await s.session.waitForPushes()
        s.sheets.isOffline = true
        for k in 0..<30 {
            s.world.now = s.world.now.addingTimeInterval(60)
            try await s.record(grade: k % 10 + 1)
        }
        await s.session.waitForPushes()
        s.sheets.isOffline = false
        let reads = s.sheets.readCount, batches = s.sheets.writeBatchCount

        try await s.session.syncNow()

        // Push: the Group sheets and the ID columns; pull: the three lists in one read, and the Group sheets.
        #expect(s.sheets.writeBatchCount - batches <= 3)
        #expect(s.sheets.readCount - reads <= 4)
        #expect(s.journal.dropFirst().count == 31)
        #expect(s.sheets.cell(s.world.groupSheet("21-1"), "C3", in: s.spreadsheet).content == .number(10))
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func firstPullOfReferenceListsSendsFourBatchesAndThreeReads() async throws {
        let world = try TestWorld()
        let (_, spreadsheet) = try await world.connectedSubject()
        let lists = ReferenceDataSet.teacherRows()
        for row in lists.students { world.sheets.teacherAppendRow(row, sheet: world.sheet(.students), in: spreadsheet) }
        for row in lists.works { world.sheets.teacherAppendRow(row, sheet: world.sheet(.works), in: spreadsheet) }
        for row in lists.questions { world.sheets.teacherAppendRow(row, sheet: world.sheet(.questions), in: spreadsheet) }
        let reads = world.sheets.readCount, batches = world.sheets.writeBatchCount

        try await world.session.syncNow()

        // Writes: the IDs, the 20 new Group sheets, their style (one more request, only on a sync that makes Group
        // sheets, so a style Google refuses never stops a sheet from being made), and their layout. Reads: the lists,
        // the Group sheets, and the spreadsheet's titles, asked once because Group sheets are to be made (a title may
        // differ only in case).
        #expect(world.sheets.writeBatchCount - batches <= 4)
        #expect(world.sheets.readCount - reads <= 3)
        let groups = Set(lists.students.map { $0[2] })
        #expect(groups.count == 20)
        for group in groups {
            let rows = world.sheets.rows(world.groupSheet(group), in: spreadsheet)
            #expect(rows.count == 27)
            #expect(rows[1] == ["", "Full Name"] + (1...29).map { "Lab \($0)" } + ["Lab Total", "Coursework"])
        }
        let settled = world.sheets.writeBatchCount
        try await world.session.syncNow()
        #expect(world.sheets.writeBatchCount == settled)
    }

    @Test func deletingDefenseRewritesJournalInOneBatch() async throws {
        let s = try await setUp()
        let first = try await s.record(grade: 4)
        s.world.setToday("2026-09-22"); try await s.record(grade: 5)
        s.world.setToday("2026-09-29"); try await s.record(grade: 6)
        await s.session.waitForPushes()
        let before = s.sheets.writeBatchCount

        try await s.session.deleteDefense(id: first.id)
        await s.session.waitForPushes()

        #expect(s.sheets.writeBatches.dropFirst(before).filter { $0.contains(s.world.sheet(.journal)) }.count == 1)
        #expect(s.journal.dropFirst().map { $0[7] } == ["1", "2"])
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func defenseWithNewQuestionWritesQuestionAndJournalTogether() async throws {
        let s = try await setUp()
        let before = s.sheets.writeBatchCount

        try await s.record(grade: 7)
        await s.session.waitForPushes()

        let touched = s.sheets.writeBatches.dropFirst(before).filter { $0.contains(s.world.sheet(.questions)) || $0.contains(s.world.sheet(.journal)) }
        #expect(touched.count == 1)
        #expect(touched.first?.isSuperset(of: [s.world.sheet(.questions), s.world.sheet(.journal)]) == true)
    }

    /// Gateway reads and write batches of one online Defense save in a Subject with `studentCount` Students and one Lab.
    private func requestsForOneDefense(studentCount: Int) async throws -> (reads: Int, writeBatches: Int) {
        let world = try TestWorld()
        let students = (0..<studentCount).map { ["", "Student\($0) Taras", "21-1"] }
        let (subject, _) = try await world.connectedSubject(students: students, works: [["", "Lab 1", "Lab"]])
        let student = try #require(world.session.students(subjectID: subject.id).first)
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        let readsBefore = world.sheets.readCount, batchesBefore = world.sheets.writeBatchCount

        _ = try await world.session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: student.id, questions: [], grade: 7, note: "")
        await world.session.waitForPushes()

        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
        return (world.sheets.readCount - readsBefore, world.sheets.writeBatchCount - batchesBefore)
    }

    private func contents(of directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }
}
