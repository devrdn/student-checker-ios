import Foundation
import Testing
@testable import MobileApp

/// The bookkeeping of the pushes started by changes: their outcomes are applied in the order the pushes ended.
@MainActor
struct BackgroundPushesTests {
    private func outcome(_ subjectID: UUID) -> PushOutcome {
        PushOutcome(subjectID: subjectID, connection: nil, failure: nil)
    }

    @Test func outcomeEndingAfterAWaiterWasResumedWaitsForThatWaiter() async {
        let pushes = BackgroundPushes()
        let a = UUID(), b = UUID(), c = UUID()
        pushes.started()
        pushes.started()
        let waiter = Task { await pushes.waitForAll().map(\.subjectID) }
        await yieldUntil { pushes.waiterCount > 0 }
        #expect(pushes.waiterCount == 1)

        #expect(pushes.ended(outcome(a)).isEmpty)
        // The last running push has ended: the waiter is resumed, but has not run yet.
        #expect(pushes.ended(outcome(b)).isEmpty)
        pushes.started()
        #expect(pushes.ended(outcome(c)).isEmpty)

        #expect(await waiter.value == [a, b, c])
    }
}
