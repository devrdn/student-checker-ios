import Foundation
import Testing
@testable import MobileApp

/// What the app pulls on its own: on coming to the foreground and when the network returns it pulls only a Subject
/// with work to do or whose last pull is 5 minutes old; the teacher's Sync and pull to refresh always pull.
@MainActor
@Suite struct AutomaticPullTests {
    /// A Subject with one Student and one Work, just pulled, and a session whose retry waits are driven by `sleeper`.
    @MainActor private struct Setup {
        let world: TestWorld
        let sleeper: ManualSleeper
        let subject: Subject
        let spreadsheet: SpreadsheetID
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }

        /// The teacher types a new Student into the spreadsheet.
        func teacherAddsStudent(_ name: String, to spreadsheet: SpreadsheetID? = nil, of subject: String = "Web development") {
            sheets.teacherAppendRow(["", name, "21-1"], sheet: world.sheet(.students, of: subject), in: spreadsheet ?? self.spreadsheet)
        }

        func lists(_ name: String, in subjectID: UUID? = nil) -> Bool {
            session.students(subjectID: subjectID ?? subject.id).contains { $0.fullName == name }
        }

        func minutesPass(_ minutes: Double) {
            world.now = world.now.addingTimeInterval(minutes * 60)
        }

        /// Lets the session's sync loop run until it waits in the sleeper or has stopped.
        func settle() async {
            await yieldUntil { !session.isSyncLoopRunning || sleeper.isWaiting }
        }
    }

    private func setUp() async throws -> Setup {
        let sleeper = ManualSleeper()
        let world = try TestWorld(sleep: { try await sleeper.sleep(for: $0) })
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        return Setup(world: world, sleeper: sleeper, subject: subject, spreadsheet: spreadsheet)
    }

    @Test func foregroundPullsASubjectOnlyFiveMinutesAfterItsLastPull() async throws {
        let s = try await setUp()
        s.teacherAddsStudent("Antonenko Ivan")
        let reads = s.sheets.readCount

        s.minutesPass(4)
        s.session.appBecameActive()
        await s.settle()
        #expect(s.sheets.readCount == reads)
        #expect(!s.lists("Antonenko Ivan"))

        s.minutesPass(1)
        s.session.appBecameActive()
        await s.settle()
        #expect(s.sheets.readCount > reads)
        #expect(s.lists("Antonenko Ivan"))
    }

    @Test func foregroundPullsTheSubjectWithPendingChangesAndNotTheOthers() async throws {
        let s = try await setUp()
        let other = try await s.world.connectedSubject("Databases", students: [["", "Bondar Oksana", "21-2"]], works: [["", "Lab 1", "Lab"]])
        let student = try #require(s.session.students(subjectID: s.subject.id).first)
        let work = try #require(s.session.works(subjectID: s.subject.id).first)
        s.sheets.requestErrors[s.spreadsheet] = .offline
        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: work.id, studentID: student.id, questions: [], grade: 7, note: "")
        await s.session.waitForPushes()
        await s.settle()
        s.sheets.requestErrors[s.spreadsheet] = nil
        s.teacherAddsStudent("Antonenko Ivan")
        s.teacherAddsStudent("Melnyk Petro", to: other.spreadsheet, of: "Databases")

        s.session.appBecameActive()
        await s.settle()

        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
        #expect(s.lists("Antonenko Ivan"))
        #expect(!s.lists("Melnyk Petro", in: other.subject.id))
    }

    @Test func subjectWhoseLastSyncFailedIsPulledAgainAtOnce() async throws {
        let s = try await setUp()
        s.sheets.requestErrors[s.spreadsheet] = .temporarilyUnavailable
        await #expect(throws: GatewayError.temporarilyUnavailable) { try await s.session.syncNow() }
        s.sheets.requestErrors[s.spreadsheet] = nil
        s.teacherAddsStudent("Antonenko Ivan")

        s.minutesPass(1)
        s.session.appBecameActive()
        await s.settle()

        #expect(s.lists("Antonenko Ivan"))
        #expect(s.session.syncError(subjectID: s.subject.id) == nil)
    }

    @Test func syncAndPullToRefreshAlwaysPull() async throws {
        let s = try await setUp()

        s.teacherAddsStudent("Antonenko Ivan")
        try await s.session.syncNow()
        #expect(s.lists("Antonenko Ivan"))

        s.teacherAddsStudent("Melnyk Petro")
        try await s.session.refreshSubject(s.subject.id)
        #expect(s.lists("Melnyk Petro"))
    }

    @Test func requestedSyncPullsEverySubject() async throws {
        let s = try await setUp()
        s.teacherAddsStudent("Antonenko Ivan")

        // As after signing in again, or turning Sync Automatically on.
        s.session.requestSync()
        await s.settle()

        #expect(s.lists("Antonenko Ivan"))
    }

    // MARK: Low Data Mode

    @Test func automaticPullWaitsOutLowDataModeQuietly() async throws {
        let s = try await setUp()
        s.sheets.isInLowDataMode = true
        s.teacherAddsStudent("Antonenko Ivan")
        s.minutesPass(10)

        s.session.appBecameActive()
        await s.settle()

        #expect(!s.lists("Antonenko Ivan"))
        #expect(s.session.syncError(subjectID: s.subject.id) == nil)
        #expect(s.session.lastSyncError == nil)
        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func pullWaitingOutLowDataModeKeepsAFailureTheTeacherMustFix() async throws {
        let s = try await setUp()
        s.sheets.teacherRenameSheet(s.world.sheet(.students), to: "Old Students", in: s.spreadsheet)
        let missing = GatewayError.sheetNotFound(s.world.sheet(.students))
        await #expect(throws: missing) { try await s.session.syncNow() }
        s.sheets.isInLowDataMode = true

        s.minutesPass(1)
        s.session.appBecameActive()
        await s.settle()

        // The banner stays; the line under it does not say "All changes synced".
        let error = s.session.syncError(subjectID: s.subject.id)
        #expect(error as? GatewayError == missing)
        #expect(s.session.lastSyncError as? GatewayError == missing)
        #expect(SyncStatus.line(error: error, pending: 0, syncsAutomatically: true) == nil)
    }

    @Test func pullWaitingOutLowDataModeClearsAFailureThatMayGoAway() async throws {
        let s = try await setUp()
        s.sheets.requestErrors[s.spreadsheet] = .temporarilyUnavailable
        await #expect(throws: GatewayError.temporarilyUnavailable) { try await s.session.syncNow() }
        s.sheets.requestErrors[s.spreadsheet] = nil
        s.sheets.isInLowDataMode = true

        s.session.appBecameActive()
        await s.settle()

        // Low Data Mode means a network is there: a failure that goes away by itself is no longer known to hold.
        #expect(s.session.syncError(subjectID: s.subject.id) == nil)
        #expect(s.session.lastSyncError == nil)
        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func changesPushedOverLowDataModeAfterGoingOfflineShowAllSynced() async throws {
        let s = try await setUp()
        let student = try #require(s.session.students(subjectID: s.subject.id).first)
        let work = try #require(s.session.works(subjectID: s.subject.id).first)
        s.sheets.requestErrors[s.spreadsheet] = .offline
        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: work.id, studentID: student.id, questions: [], grade: 7, note: "")
        await s.session.waitForPushes()
        await s.settle()
        #expect(s.session.syncError(subjectID: s.subject.id) as? GatewayError == .offline)

        // The network returns, in Low Data Mode: the push goes, the pull waits.
        s.sheets.requestErrors[s.spreadsheet] = nil
        s.sheets.isInLowDataMode = true
        s.session.networkBecameAvailable()
        await s.settle()

        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
        let error = s.session.syncError(subjectID: s.subject.id)
        #expect(error == nil)
        #expect(s.session.lastSyncError == nil)
        #expect(SyncStatus.line(error: error, pending: 0, syncsAutomatically: true).map { String(localized: $0) } == "All changes synced")
    }

    @Test func lowDataModeStillPushesChanges() async throws {
        let s = try await setUp()
        s.sheets.isInLowDataMode = true
        let student = try #require(s.session.students(subjectID: s.subject.id).first)
        let work = try #require(s.session.works(subjectID: s.subject.id).first)

        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: work.id, studentID: student.id, questions: [], grade: 7, note: "")
        await s.session.waitForPushes()

        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
        #expect(s.sheets.rows(s.world.sheet(.journal), in: s.spreadsheet).count == 2)
        #expect(s.session.lastSyncError == nil)
    }

    @Test func teachersSyncPullsInLowDataMode() async throws {
        let s = try await setUp()
        s.sheets.isInLowDataMode = true
        s.teacherAddsStudent("Antonenko Ivan")

        try await s.session.syncNow()

        #expect(s.lists("Antonenko Ivan"))
    }

    @Test func signingInPullsInLowDataMode() async throws {
        let s = try await setUp()
        s.sheets.isInLowDataMode = true
        s.teacherAddsStudent("Antonenko Ivan")

        // As after signing in again.
        s.session.requestSync()
        await s.settle()

        #expect(s.lists("Antonenko Ivan"))
    }

    @Test func turningSyncOnPullsInLowDataMode() async throws {
        let s = try await setUp()
        s.session.setSyncsAutomatically(false)
        s.sheets.isInLowDataMode = true
        s.teacherAddsStudent("Antonenko Ivan")

        s.session.setSyncsAutomatically(true)
        await s.settle()

        #expect(s.lists("Antonenko Ivan"))
    }

    // MARK: Network and foreground

    @Test func networkReturnInTheBackgroundDoesNothing() async throws {
        let s = try await setUp()
        s.minutesPass(10)
        let reads = s.sheets.readCount

        s.session.appWentToBackground()
        s.session.networkBecameAvailable()

        #expect(!s.session.isSyncLoopRunning)
        for _ in 0..<100 { await Task.yield() }
        #expect(s.sheets.readCount == reads)
    }

    @Test func foregroundAndNetworkReturnDuringASyncJoinIt() async throws {
        let s = try await setUp()
        let readsBeforeOne = s.sheets.readCount
        s.session.requestSync()
        await s.settle()
        let readsPerSync = s.sheets.readCount - readsBeforeOne
        #expect(readsPerSync > 0)

        let readsBefore = s.sheets.readCount
        s.session.requestSync()
        await yieldUntil { s.sheets.readCount > readsBefore }
        // The phone wakes: the scene becomes active, then the network is back. Neither brings work of its own.
        s.session.appBecameActive()
        s.session.networkBecameAvailable()
        await s.settle()

        #expect(s.sheets.readCount - readsBefore == readsPerSync)
        #expect(!s.session.isSyncLoopRunning)
    }
}
