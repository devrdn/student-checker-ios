import Foundation
import Testing
@testable import MobileApp

@MainActor
@Suite struct SyncRetryTests {
    /// A Subject with one Student and one Work, a pair on that Work, and a session whose retry waits are driven by
    /// `sleeper`.
    @MainActor private struct Setup {
        let world: TestWorld
        let sleeper: ManualSleeper
        let subject: Subject
        let spreadsheet: SpreadsheetID
        let student: Student
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        /// The Journal's rows below its header.
        var journalRows: [[String]] { Array(sheets.rows(world.sheet(.journal), in: spreadsheet).dropFirst()) }
        var pending: Bool { session.hasPendingChanges(subjectID: subject.id) }
        var lastGatewayError: GatewayError? { session.lastSyncError as? GatewayError }

        func record() async throws {
            _ = try await session.recordDefense(studentID: student.id, questions: [], grade: 7, note: "")
            await session.waitForPushes()
        }

        func settle() async {
            await SyncRetryTests.settle(session, sleeper)
        }

        func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
            await SyncRetryTests.until(condition, sourceLocation: sourceLocation)
        }
    }

    /// Lets the session's sync loop run until it waits in the sleeper or has stopped.
    private static func settle(_ session: TeacherSession, _ sleeper: ManualSleeper) async {
        await until { !session.isSyncLoopRunning || sleeper.isWaiting }
    }

    /// Yields to the loop until `condition` holds; records an issue if it never does.
    private static func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<10_000 {
            if condition() { return }
            await Task.yield()
        }
        Issue.record("The condition never held", sourceLocation: sourceLocation)
    }

    private func setUp() async throws -> Setup {
        let sleeper = ManualSleeper()
        let world = try TestWorld(sleep: { try await sleeper.sleep(for: $0) })
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]]
        )
        let student = try #require(world.session.students(subjectID: subject.id).first)
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        try world.session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        return Setup(world: world, sleeper: sleeper, subject: subject, spreadsheet: spreadsheet, student: student)
    }

    private func seconds(_ values: Int...) -> [Duration] { values.map { .seconds($0) } }

    @Test func offlineSaveRetriesAfterFiveSecondsThenBacksOffToFiveMinutes() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        #expect(s.pending)

        await s.settle()
        #expect(s.sleeper.requested == seconds(5))
        for _ in 0..<7 {
            s.sleeper.resume()
            await s.settle()
        }

        #expect(s.sleeper.requested == seconds(5, 10, 20, 40, 80, 160, 300, 300))
        #expect(s.sleeper.isWaiting)
        #expect(s.lastGatewayError == .offline)
        #expect(s.pending)
        #expect(s.journalRows.isEmpty)
    }

    @Test func retryPushesOnceBackOnline() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()

        s.sheets.isOffline = false
        s.sleeper.resume()
        await s.settle()

        #expect(s.journalRows.count == 1)
        #expect(s.session.pendingChangeCount(subjectID: s.subject.id) == 0)
        #expect(s.session.lastSyncError == nil)
        #expect(s.sleeper.requested == seconds(5))
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func backgroundCancelsTheWaitingRetryAndForegroundSyncsAtOnce() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        #expect(s.sleeper.isWaiting)

        s.session.appWentToBackground()
        #expect(!s.sleeper.isWaiting)
        await s.until { s.sleeper.cancelledWaits == 1 }
        #expect(!s.session.isSyncLoopRunning)

        // Online again while in the background: nothing syncs until the app is active.
        s.sheets.isOffline = false
        let reads = s.sheets.readCount, writes = s.sheets.writeBatchCount
        for _ in 0..<100 { await Task.yield() }
        #expect(s.sheets.readCount == reads)
        #expect(s.sheets.writeBatchCount == writes)
        #expect(s.journalRows.isEmpty)

        s.session.appBecameActive()
        await s.settle()

        #expect(s.journalRows.count == 1)
        #expect(!s.pending)
        #expect(s.sleeper.requested == seconds(5))
    }

    @Test func stopSyncingCancelsAWaitingRetry() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        #expect(s.sleeper.isWaiting)

        s.session.stopSyncing()
        #expect(!s.session.isSyncLoopRunning)

        // Online again: a retry that still ran would read and write the spreadsheet.
        s.sheets.isOffline = false
        let reads = s.sheets.readCount, writes = s.sheets.writeBatchCount
        s.sleeper.resume()
        for _ in 0..<100 { await Task.yield() }
        #expect(s.sheets.readCount == reads)
        #expect(s.sheets.writeBatchCount == writes)
        #expect(s.journalRows.isEmpty)
        #expect(s.pending)

        // A later request starts a new loop.
        s.session.requestSync()
        await s.settle()
        #expect(s.journalRows.count == 1)
        #expect(!s.pending)
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func removingTheLastSubjectStopsTheSyncLoop() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        #expect(s.sleeper.isWaiting)

        try s.session.removeSubject(subjectID: s.subject.id, discardingPendingChanges: true)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.session.subjects.isEmpty)

        // A new Subject and a request start a loop again.
        let another = try s.session.createSubject(name: "Another")
        s.session.requestSync()
        #expect(s.session.isSyncLoopRunning)
        await s.settle()
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.session.subjects.map(\.id) == [another.id])
    }

    @Test func removingOneOfTwoSubjectsKeepsTheSyncLoop() async throws {
        let s = try await setUp()
        _ = try s.session.createSubject(name: "Another")
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        #expect(s.sleeper.isWaiting)

        try s.session.removeSubject(subjectID: s.subject.id, discardingPendingChanges: true)
        #expect(s.session.isSyncLoopRunning)
        #expect(s.sleeper.isWaiting)
    }

    @Test func networkComingBackSyncsAtOnceAndResetsTheDelay() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        s.sleeper.resume()
        await s.settle()
        #expect(s.sleeper.requested == seconds(5, 10))

        s.sheets.isOffline = false
        s.session.networkBecameAvailable()
        await s.settle()
        #expect(s.journalRows.count == 1)
        #expect(!s.pending)

        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        #expect(s.sleeper.requested == seconds(5, 10, 5))
    }

    @Test func networkComingBackResetsTheDelayEvenWhenTheSyncFailsAgain() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()
        s.sleeper.resume()
        await s.settle()
        s.sleeper.resume()
        await s.settle()
        #expect(s.sleeper.requested == seconds(5, 10, 20))

        // The phone sees a network, but the spreadsheet is still out of reach.
        s.session.networkBecameAvailable()
        await s.settle()

        #expect(s.sleeper.requested == seconds(5, 10, 20, 5))
        #expect(s.sleeper.cancelledWaits == 1)
        #expect(s.pending)
    }

    @Test(arguments: [GatewayError.notSignedIn, .permissionDenied, .spreadsheetNotFound, .sheetNotFound("Journal")])
    func permanentFailureIsNotRetried(error: GatewayError) async throws {
        let s = try await setUp()
        s.sheets.failNextRequest(with: error)
        try await s.record()
        await s.settle()
        #expect(s.lastGatewayError == error)
        #expect(s.sleeper.requested.isEmpty)

        s.sheets.failNextRequest(with: error)
        s.session.requestSync()
        await s.settle()

        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.lastGatewayError == error)
        #expect(s.pending)
        #expect(s.journalRows.isEmpty)
    }

    @Test func anotherSubjectsRetryableFailureKeepsRetryingPastAPermanentOne() async throws {
        let sleeper = ManualSleeper()
        let world = try TestWorld(sleep: { try await sleeper.sleep(for: $0) })
        let session = world.session
        let a = try await world.connectedSubject("Web development", students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let b = try await world.connectedSubject("Databases", students: [["", "Antonenko Ivan", "21-2"]], works: [["", "Lab 1", "Lab"]])
        func recordDefense(in subjectID: UUID, group: String) async throws {
            let student = try #require(session.students(subjectID: subjectID).first)
            let work = try #require(session.works(subjectID: subjectID).first)
            try session.startPair(subjectID: subjectID, group: group, subgroup: nil, workID: work.id)
            _ = try await session.recordDefense(studentID: student.id, questions: [], grade: 7, note: "")
            await session.waitForPushes()
        }
        let journal = world.sheet(.journal)

        // The teacher renamed A's Journal: A's Defense cannot be written until it is back.
        world.sheets.teacherRenameSheet(journal, to: "Old journal", in: a.spreadsheet)
        try await recordDefense(in: a.subject.id, group: "21-1")
        await Self.settle(session, sleeper)
        #expect(session.lastSyncError as? GatewayError == .sheetNotFound(journal))
        #expect(sleeper.requested.isEmpty)

        // B's spreadsheet is out of reach for a while.
        world.sheets.requestErrors[b.spreadsheet] = .temporarilyUnavailable
        try await recordDefense(in: b.subject.id, group: "21-2")
        await Self.settle(session, sleeper)
        #expect(sleeper.requested == seconds(5))

        // A fails for good and B again: the permanent failure is shown, and B is still retried.
        sleeper.resume()
        await Self.settle(session, sleeper)
        #expect(sleeper.requested == seconds(5, 10))
        #expect(session.lastSyncError as? GatewayError == .sheetNotFound(journal))

        world.sheets.requestErrors[b.spreadsheet] = nil
        sleeper.resume()
        await Self.settle(session, sleeper)

        #expect(world.sheets.rows(journal, in: b.spreadsheet).dropFirst().count == 1)
        #expect(!session.hasPendingChanges(subjectID: b.subject.id))
        #expect(session.hasPendingChanges(subjectID: a.subject.id))
        #expect(session.lastSyncError as? GatewayError == .sheetNotFound(journal))
        #expect(sleeper.requested == seconds(5, 10))
        #expect(!session.isSyncLoopRunning)
    }

    @Test func successfulSaveClearsTheLastSyncError() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        #expect(s.lastGatewayError == .offline)

        s.sheets.isOffline = false
        try await s.record()

        #expect(s.session.lastSyncError == nil)
        #expect(s.journalRows.count == 2)
        #expect(!s.pending)
    }

    @Test func syncNowThatSucceedsClearsTheLoopsError() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        s.session.requestSync()
        await s.settle()
        #expect(s.lastGatewayError == .offline)

        s.sheets.isOffline = false
        try await s.session.syncNow()

        #expect(s.session.lastSyncError == nil)
    }

    @Test func syncNowThatFailsShowsThePermanentFailureFirst() async throws {
        let world = try TestWorld()
        let a = try await world.connectedSubject("Web development", students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let b = try await world.connectedSubject("Databases", students: [["", "Antonenko Ivan", "21-2"]], works: [["", "Lab 1", "Lab"]])
        world.sheets.requestErrors[a.spreadsheet] = .temporarilyUnavailable
        world.sheets.requestErrors[b.spreadsheet] = .permissionDenied

        await #expect(throws: GatewayError.temporarilyUnavailable) { try await world.session.syncNow() }

        #expect(world.session.lastSyncError as? GatewayError == .permissionDenied)
    }

    @Test func backgroundRightAfterAFailedSaveStopsTheRetryBeforeItWaits() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        // In the same turn of the main actor as the failed push: the retry loop exists but has not started yet.
        s.session.appWentToBackground()
        await s.settle()

        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.sleeper.isWaiting)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.pending)
    }

    @Test func requestRightAfterAFailedSaveSyncsWithoutWaiting() async throws {
        let s = try await setUp()
        s.sheets.isOffline = true
        try await s.record()
        // In the same turn of the main actor as the failed push: the request replaces the retry's first wait.
        s.sheets.isOffline = false
        s.session.requestSync()
        await s.settle()

        #expect(s.sleeper.requested.isEmpty)
        #expect(s.journalRows.count == 1)
        #expect(!s.pending)
        #expect(s.session.lastSyncError == nil)
        #expect(!s.session.isSyncLoopRunning)
    }

    @Test func rateLimitIsRetried() async throws {
        let s = try await setUp()
        s.sheets.failNextRequest(with: .rateLimited)
        try await s.record()
        await s.settle()
        #expect(s.sleeper.requested == seconds(5))
        #expect(s.lastGatewayError == .rateLimited)
        #expect(s.journalRows.isEmpty)

        s.sleeper.resume()
        await s.settle()

        #expect(s.journalRows.count == 1)
        #expect(!s.pending)
        #expect(s.session.lastSyncError == nil)
    }

    @Test func requestsDuringASyncRunOneMoreSyncInTheSameLoop() async throws {
        let s = try await setUp()
        let readsBefore = s.sheets.readCount
        s.session.requestSync()
        // Made before the sync has started: that sync serves them too.
        s.session.requestSync()
        await s.settle()
        let readsPerSync = s.sheets.readCount - readsBefore
        #expect(readsPerSync > 1)

        let readsBeforeTwo = s.sheets.readCount
        s.session.requestSync()
        await s.until { s.sheets.readCount > readsBeforeTwo }
        // The sync has read the lists and goes on: these two ask for one more sync after it, not a loop each.
        s.session.requestSync()
        s.session.requestSync()
        #expect(s.session.isSyncLoopRunning)
        await s.settle()

        #expect(s.sheets.readCount - readsBeforeTwo == 2 * readsPerSync)
        #expect(s.session.lastSyncError == nil)
        #expect(s.sleeper.requested.isEmpty)
    }

    @Test func failedPushDuringASyncWaitsBeforeRetrying() async throws {
        let sleeper = ManualSleeper()
        let world = try TestWorld(sleep: { try await sleeper.sleep(for: $0) })
        let session = world.session
        let a = try await world.connectedSubject("Web development", students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let b = try await world.connectedSubject("Databases", students: [["", "Antonenko Ivan", "21-2"]], works: [["", "Lab 1", "Lab"]])
        let student = try #require(session.students(subjectID: b.subject.id).first)
        let work = try #require(session.works(subjectID: b.subject.id).first)
        try session.startPair(subjectID: b.subject.id, group: "21-2", subgroup: nil, workID: work.id)
        // One sync of A, measured on its own.
        let readsBeforeA = world.sheets.readCount
        try await session.refreshSubject(a.subject.id)
        let readsPerSyncOfA = world.sheets.readCount - readsBeforeA
        #expect(readsPerSyncOfA > 0)
        // B's spreadsheet is out of reach: its requests fail before they read anything, so every read is A's.
        world.sheets.requestErrors[b.spreadsheet] = .offline

        let readsBefore = world.sheets.readCount
        session.requestSync()
        // In the same turn: the loop's task runs first and takes the sync gate for A, so B's push queues behind A's
        // sync and fails while the loop is still syncing (before B's own sync, which queues after the push).
        _ = try await session.recordDefense(studentID: student.id, questions: [], grade: 7, note: "")
        await Self.until { world.sheets.readCount > readsBefore }
        await Self.settle(session, sleeper)

        #expect(sleeper.requested == seconds(5))
        #expect(sleeper.isWaiting)
        #expect(world.sheets.readCount - readsBefore == readsPerSyncOfA)
        #expect(session.hasPendingChanges(subjectID: b.subject.id))
    }

    @Test func requestDuringASyncDoesNotSyncAgainInTheBackground() async throws {
        let s = try await setUp()
        let readsBeforeOne = s.sheets.readCount
        s.session.requestSync()
        await s.settle()
        let readsPerSync = s.sheets.readCount - readsBeforeOne

        let readsBefore = s.sheets.readCount
        s.session.requestSync()
        await s.until { s.sheets.readCount > readsBefore }
        s.session.requestSync()
        s.session.appWentToBackground()
        await s.settle()

        #expect(s.sheets.readCount - readsBefore == readsPerSync)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.sleeper.requested.isEmpty)
    }

    @Test func failedSaveInTheBackgroundStartsNoRetry() async throws {
        let s = try await setUp()
        s.session.appWentToBackground()
        s.sheets.isOffline = true
        try await s.record()
        await s.settle()

        #expect(s.lastGatewayError == .offline)
        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.pending)
    }

    @Test func pushRefusedByTheCoreStartsNoRetry() async throws {
        let s = try await setUp()
        s.sheets.teacherDeleteRow(at: 1, sheet: s.world.sheet(.summary), in: s.spreadsheet)
        try await s.record()
        await s.settle()

        #expect(s.session.lastSyncError as? TeacherSessionError == .summaryLayoutDamaged)
        #expect(s.sleeper.requested.isEmpty)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.pending)
    }

    @Test func stopSyncingMidSyncLeavesNoSyncError() async throws {
        let s = try await setUp()
        let readsBefore = s.sheets.readCount
        s.session.requestSync()
        await s.until { s.sheets.readCount > readsBefore }

        s.session.stopSyncing()
        let readsAtStop = s.sheets.readCount
        for _ in 0..<100 { await Task.yield() }

        #expect(s.session.syncError(subjectID: s.subject.id) == nil)
        #expect(s.session.lastSyncError == nil)
        #expect(!s.session.isSyncLoopRunning)
        #expect(s.sheets.readCount == readsAtStop)

        // A later request starts a new loop, which syncs.
        s.session.requestSync()
        await s.settle()
        #expect(s.sheets.readCount > readsAtStop)
        #expect(s.session.lastSyncError == nil)
        #expect(!s.session.isSyncLoopRunning)
    }
}
