import Foundation
import Network

/// Tells the app when the network comes back: calls `onAvailable` on the main actor each time the path goes from
/// unsatisfied to satisfied.
final class NetworkWatcher {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "NetworkWatcher")
    private let onAvailable: @MainActor () -> Void

    init(onAvailable: @escaping @MainActor () -> Void) {
        self.onAvailable = onAvailable
    }

    func start() {
        let onAvailable = onAvailable
        // Only the monitor's own queue touches this.
        nonisolated(unsafe) var wasSatisfied: Bool?
        monitor.pathUpdateHandler = { path in
            let isSatisfied = path.status == .satisfied
            let cameBack = wasSatisfied == false && isSatisfied
            wasSatisfied = isSatisfied
            guard cameBack else { return }
            Task { @MainActor in onAvailable() }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
