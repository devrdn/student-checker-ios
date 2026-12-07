import Foundation

/// Lets one sync (push or pull) run at a time. A caller that arrives while one is running waits for it,
/// then runs; waiting callers run in arrival order, so no request is lost.
final class SyncGate {
    private var isBusy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ work: () async throws -> T) async throws -> T {
        if isBusy {
            // The finishing run hands the gate over without releasing it.
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isBusy = true
        }
        defer {
            if waiting.isEmpty {
                isBusy = false
            } else {
                waiting.removeFirst().resume()
            }
        }
        return try await work()
    }
}
