import Foundation
import Testing
@testable import MobileApp

/// A change returns once it is saved on the phone; its push runs afterwards, and its failure shows on its own Subject.
@MainActor
struct BackgroundPushTests {
    /// A connected Subject with one Student and one Work.
    @MainActor private struct Classroom {
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let student: Student
        let work: Work
    }

    private func classroom(_ world: TestWorld, _ name: String = "Web development", student: String = "Shevchenko Taras",
                           group: String = "21-1") async throws -> Classroom {
        let (subject, spreadsheet) = try await world.connectedSubject(name, students: [["", student, group]], works: [["", "Lab 1", "Lab"]])
        let student = try #require(world.session.students(subjectID: subject.id).first)
        let work = try #require(world.session.works(subjectID: subject.id).first)
        return Classroom(subject: subject, spreadsheet: spreadsheet, student: student, work: work)
    }

    /// Records a Defense of its Student.
    @discardableResult
    private func record(in classroom: Classroom, _ session: TeacherSession) async throws -> DefenseRecord {
        return try await session.recordDefense(subjectID: classroom.subject.id, workID: classroom.work.id, studentID: classroom.student.id, questions: [], grade: 7, note: "")
    }

    private func journalRows(_ world: TestWorld, _ classroom: Classroom) -> [[String]] {
        Array(world.sheets.rows(world.sheet(.journal, of: classroom.subject.name), in: classroom.spreadsheet).dropFirst())
    }

    @Test func recordDefenseReturnsBeforeThePushFinishes() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)

        let record = try await record(in: a, session)

        #expect(record.attempt == 1)
        #expect(session.pendingChangeCount(subjectID: a.subject.id) > 0)
        #expect(journalRows(world, a).isEmpty)

        await session.waitForPushes()

        #expect(journalRows(world, a).count == 1)
        #expect(session.pendingChangeCount(subjectID: a.subject.id) == 0)
    }

    @Test func offlineChangeStaysPendingUntilTheNetworkIsBack() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)
        world.sheets.isOffline = true

        try await record(in: a, session)
        await session.waitForPushes()

        #expect(journalRows(world, a).isEmpty)
        #expect(session.pendingChangeCount(subjectID: a.subject.id) > 0)

        world.sheets.isOffline = false
        try await session.syncNow()

        #expect(journalRows(world, a).count == 1)
    }

    @Test func recordedDefenseSurvivesItsSubjectBeingRemovedDuringThePush() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)

        let record = try await record(in: a, session)
        try session.removeSubject(subjectID: a.subject.id, discardingPendingChanges: true)

        #expect(record.studentID == a.student.id)
        #expect(record.attempt == 1)
        await session.waitForPushes()
        #expect(session.subjects.isEmpty)
        #expect(journalRows(world, a).isEmpty)
    }

    @Test func removingASubjectDuringItsPushLeavesNoSyncError() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)

        let readsBefore = world.sheets.readCount
        try await record(in: a, session)
        // Removed once the push has started reading, so the push fails on the Subject it no longer finds.
        await yieldUntil { world.sheets.readCount > readsBefore }
        try session.removeSubject(subjectID: a.subject.id, discardingPendingChanges: true)
        await session.waitForPushes()

        #expect(session.subjects.isEmpty)
        #expect(session.lastSyncError == nil)
        #expect(session.syncError(subjectID: a.subject.id) == nil)
        #expect(!session.isSyncLoopRunning)
    }

    /// Two connected Subjects, A's Journal renamed by the teacher, and a Defense recorded on each.
    private func twoSubjectsWithAMissingJournal() async throws -> (world: TestWorld, a: Classroom, b: Classroom) {
        let world = try TestWorld()
        let a = try await classroom(world, "Web development")
        let b = try await classroom(world, "Databases", student: "Antonenko Ivan", group: "21-2")
        world.sheets.teacherRenameSheet(world.sheet(.journal), to: "Old journal", in: a.spreadsheet)
        try await record(in: a, world.session)
        try await record(in: b, world.session)
        await world.session.waitForPushes()
        return (world, a, b)
    }

    @Test func subjectErrorShowsOnlyOnItsSubject() async throws {
        let (world, a, b) = try await twoSubjectsWithAMissingJournal()

        #expect(world.session.syncError(subjectID: a.subject.id) as? GatewayError == .sheetNotFound(world.sheet(.journal)))
        #expect(world.session.syncError(subjectID: b.subject.id) == nil)
    }

    @Test func anotherSubjectsPushDoesNotClearASubjectsError() async throws {
        let (world, a, b) = try await twoSubjectsWithAMissingJournal()

        try await record(in: b, world.session)
        await world.session.waitForPushes()

        #expect(journalRows(world, b).count == 2)
        #expect(world.session.syncError(subjectID: a.subject.id) as? GatewayError == .sheetNotFound(world.sheet(.journal)))
    }

    @Test func subjectErrorClearsWhenItsSubjectSyncs() async throws {
        let (world, a, _) = try await twoSubjectsWithAMissingJournal()

        world.sheets.teacherRenameSheet("Old journal", to: world.sheet(.journal), in: a.spreadsheet)
        try await world.session.syncNow()

        #expect(world.session.syncError(subjectID: a.subject.id) == nil)
        #expect(journalRows(world, a).count == 1)
    }

    // MARK: Refreshing, connecting and disconnecting one Subject

    @Test func refreshClearsTheSubjectsErrorOnceItSyncs() async throws {
        let (world, a, b) = try await twoSubjectsWithAMissingJournal()

        world.sheets.teacherRenameSheet("Old journal", to: world.sheet(.journal), in: a.spreadsheet)
        try await world.session.refreshSubject(a.subject.id)

        #expect(world.session.syncError(subjectID: a.subject.id) == nil)
        #expect(world.session.syncError(subjectID: b.subject.id) == nil)
        #expect(journalRows(world, a).count == 1)
    }

    @Test func failedRefreshShowsOnItsSubject() async throws {
        let world = try TestWorld()
        let a = try await classroom(world, "Web development")
        let b = try await classroom(world, "Databases", student: "Antonenko Ivan", group: "21-2")
        world.sheets.teacherRenameSheet(world.sheet(.students), to: "Old students", in: a.spreadsheet)

        await #expect(throws: GatewayError.sheetNotFound(world.sheet(.students))) {
            try await world.session.refreshSubject(a.subject.id)
        }

        #expect(world.session.syncError(subjectID: a.subject.id) as? GatewayError == .sheetNotFound(world.sheet(.students)))
        #expect(world.session.syncError(subjectID: b.subject.id) == nil)
    }

    @Test func cancelledRefreshLeavesNoSyncError() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)

        // The refresh's first read waits until the refresh is cancelled, so it connects as a cancelled task's does.
        world.sheets.parkNextRead()
        let task = Task { try await session.refreshSubject(a.subject.id) }
        await world.sheets.waitUntilReadIsParked()
        task.cancel()
        world.sheets.resumeParkedRead()
        let result = await task.result

        #expect(throws: CancellationError.self) { try result.get() }
        #expect(session.syncError(subjectID: a.subject.id) == nil)
    }

    @Test func cancelledRefreshFailingWithAnotherErrorLeavesNoSyncError() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)
        // Once the refresh is cancelled, its requests fail as if the network had gone, not with a cancellation.
        world.sheets.failsCancelledRequestsWith = .offline

        world.sheets.parkNextRead()
        let task = Task { try await session.refreshSubject(a.subject.id) }
        await world.sheets.waitUntilReadIsParked()
        task.cancel()
        world.sheets.resumeParkedRead()
        let result = await task.result

        #expect(throws: GatewayError.offline) { try result.get() }
        #expect(session.syncError(subjectID: a.subject.id) == nil)
    }

    @Test func refreshEndingAfterDisconnectLeavesNoSyncError() async throws {
        let world = try TestWorld()
        let session = world.session
        let a = try await classroom(world)

        world.sheets.parkNextRead()
        let task = Task { try await session.refreshSubject(a.subject.id) }
        await world.sheets.waitUntilReadIsParked()
        // While the refresh's first read waits: that read fails, after the Subject was disconnected.
        try session.disconnect(subjectID: a.subject.id)
        world.sheets.requestErrors[a.spreadsheet] = .permissionDenied
        world.sheets.resumeParkedRead()
        let result = await task.result

        #expect(throws: GatewayError.permissionDenied) { try result.get() }
        #expect(session.syncError(subjectID: a.subject.id) == nil)
    }

    @Test func disconnectClearsTheSubjectsError() async throws {
        let (world, a, _) = try await twoSubjectsWithAMissingJournal()

        try world.session.disconnect(subjectID: a.subject.id)

        #expect(world.session.syncError(subjectID: a.subject.id) == nil)
    }

    @Test func connectKeepsTheOutcomeOfItsSyncOnTheSubject() async throws {
        let (world, a, _) = try await twoSubjectsWithAMissingJournal()
        let session = world.session
        try session.disconnect(subjectID: a.subject.id)
        world.sheets.teacherRenameSheet("Old journal", to: world.sheet(.journal), in: a.spreadsheet)

        // Connecting again pushes the pending Defense, and that push fails.
        world.sheets.failNextBatchBeforeApplying = true
        await #expect(throws: GatewayError.offline) {
            try await session.connectToExistingSpreadsheet(subjectID: a.subject.id, spreadsheetID: a.spreadsheet)
        }
        #expect(session.syncError(subjectID: a.subject.id) as? GatewayError == .offline)

        try await session.refreshSubject(a.subject.id)
        #expect(session.syncError(subjectID: a.subject.id) == nil)
        #expect(journalRows(world, a).count == 1)
    }
}
