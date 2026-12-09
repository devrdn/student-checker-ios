import Foundation
import Testing
@testable import MobileApp

/// The "Sync Automatically" switch: off, the app never syncs on its own; the teacher's Sync and pull to refresh
/// still do.
@MainActor
@Suite struct SyncSwitchTests {
    /// A Subject with one Student and one Work, and a session whose retry waits are driven by `sleeper`.
    @MainActor private struct Setup {
        let world: TestWorld
        let sleeper: ManualSleeper
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let student: Student
        let work: Work
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        /// The Journal's rows below its header.
        var journalRows: [[String]] { Array(sheets.rows(world.sheet(.journal), in: spreadsheet).dropFirst()) }
        var pendingCount: Int { session.pendingChangeCount(subjectID: subject.id) }

        func record() async throws {
            _ = try await session.recordDefense(subjectID: subject.id, workID: work.id, studentID: student.id, questions: [], grade: 7, note: "")
            await session.waitForPushes()
        }

        /// Lets the session's sync loop run until it waits in the sleeper or has stopped.
        func settle() async {
            await until { !session.isSyncLoopRunning || sleeper.isWaiting }
        }

        /// Yields to the loop until `condition` holds; records an issue if it never does.
        func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
            for _ in 0..<10_000 {
                if condition() { return }
                await Task.yield()
            }
            Issue.record("The condition never held", sourceLocation: sourceLocation)
        }
    }

    /// The operations one Defense queues: its Journal row and its Summary cell.
    private static let operationsPerDefense = 2

    private func setUp() async throws -> Setup {
        let sleeper = ManualSleeper()
        let world = try TestWorld(sleep: { try await sleeper.sleep(for: $0) })
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]]
        )
        let student = try #require(world.session.students(subjectID: subject.id).first)
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        return Setup(world: world, sleeper: sleeper, subject: subject, spreadsheet: spreadsheet, student: student, work: lab1)
    }

    @Test func syncIsAutomaticByDefault() async throws {
        let s = try await setUp()
        #expect(s.session.syncsAutomatically)
    }

    @Test func withSyncOffAChangeStaysOnThePhone() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        let reads = s.sheets.readCount, writes = s.sheets.writeBatchCount

        try await s.record()

        #expect(s.pendingCount == Self.operationsPerDefense)
        #expect(s.sheets.readCount == reads)
        #expect(s.sheets.writeBatchCount == writes)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.journalRows.isEmpty)
    }

    @Test func withSyncOffLaunchForegroundAndNetworkDoNotSync() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        let reads = s.sheets.readCount

        s.session.appBecameActive()
        s.session.networkBecameAvailable()
        s.session.requestSync()
        for _ in 0..<100 { await Task.yield() }

        #expect(s.sheets.readCount == reads)
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func withSyncOffSyncNowStillSyncs() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        try await s.record()

        try await s.session.syncNow()

        #expect(s.pendingCount == 0)
        #expect(s.journalRows.count == 1)
    }

    @Test func withSyncOffAFailedSyncNowStartsNoRetry() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        s.sheets.isOffline = true
        try await s.record()

        try? await s.session.syncNow()
        await s.settle()

        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.pendingCount == Self.operationsPerDefense)
    }

    @Test func withSyncOffPullToRefreshPulls() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        s.sheets.teacherAppendRow(["", "Antonenko Ivan", "21-1"], sheet: s.world.sheet(.students), in: s.spreadsheet)

        try await s.session.refreshSubject(s.subject.id)

        #expect(s.session.students(subjectID: s.subject.id).map(\.fullName).contains("Antonenko Ivan"))
    }

    @Test func turningSyncOnSyncsOnce() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        // One sync with one Defense pending, measured on its own.
        try await s.record()
        let readsBeforeOne = s.sheets.readCount
        try await s.session.syncNow()
        let readsPerSync = s.sheets.readCount - readsBeforeOne
        #expect(readsPerSync > 0)
        try await s.record()
        #expect(s.pendingCount == Self.operationsPerDefense)

        let readsBefore = s.sheets.readCount
        s.session.setSyncsAutomatically(true)
        #expect(s.session.syncsAutomatically)
        await s.settle()

        #expect(s.pendingCount == 0)
        #expect(s.journalRows.count == 2)
        #expect(s.sheets.readCount - readsBefore == readsPerSync)
        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func turningSyncOffStopsAWaitingRetry() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        #expect(s.sleeper.isWaiting)

        s.session.setSyncsAutomatically(false)

        #expect(!s.session.isSyncLoopRunning)
        await s.until { s.sleeper.cancelledWaits == 1 }
        #expect(s.sleeper.cancelledWaits == 1)
        #expect(s.sleeper.requested == [.seconds(5)])
    }

    @Test func syncSwitchIsRememberedAfterRestart() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)

        try await s.world.restart()

        #expect(!s.session.syncsAutomatically)
        try await s.record()
        #expect(s.pendingCount == Self.operationsPerDefense)
        #expect(s.journalRows.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
    }
}
