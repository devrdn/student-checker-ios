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
}
