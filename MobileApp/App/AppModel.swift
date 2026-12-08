import Foundation
import Observation

/// Owns the Google account, the session and the network watcher for the running app.
@Observable
final class AppModel {
    let account: GoogleAccount
    /// Nil when the working copy file could not be read; `startupError` says why. The file is never overwritten.
    let session: TeacherSession?
    let store: FileWorkingCopyStore
    let startupError: String?
    @ObservationIgnored private var network: NetworkWatcher?
    @ObservationIgnored private var hasRestored = false
    /// True at launch and after the scene went to the background; false while the app stays in the foreground,
    /// including while it is only inactive (Control Center, Google's sign-in sheet, Face ID).
    @ObservationIgnored private var isComingToForeground = true

    init() {
        let clientID = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String
        let account = GoogleAccount(clientID: clientID)
        self.account = account

        let url = URL.applicationSupportDirectory.appending(path: "WorkingCopy.json")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = FileWorkingCopyStore(url: url)
        self.store = store
        let gateway = GoogleSheetsGateway(transport: URLSessionTransport(),
                                          accessToken: { forceRefresh in try await account.accessToken(forceRefresh: forceRefresh) },
                                          tokenRejected: { await account.tokenWasRejected() })
        do {
            session = try TeacherSession(gateway: gateway, store: store)
            startupError = nil
        } catch {
            session = nil
            startupError = "The saved data could not be read: \(error.localizedDescription)"
        }
        network = NetworkWatcher { [weak self] in self?.session?.networkBecameAvailable() }
        network?.start()
    }

    /// Syncs at launch and on coming back from the background, not after the app was only inactive. Call it from the
    /// scene-phase handler itself, so that a move to the background after it is never undone by it.
    func sceneBecameActive() {
        if isComingToForeground {
            isComingToForeground = false
            session?.appBecameActive()
        }
        if !hasRestored {
            hasRestored = true
            // The sync does not wait for the restore: its first access token joins the restore in flight.
            let account = account
            Task { await account.restore() }
        }
    }

    /// Call it from the scene-phase handler itself, so that it runs in the order the phases came in.
    func sceneWentToBackground() {
        isComingToForeground = true
        session?.appWentToBackground()
        let store = store
        Task { try? await store.flush() }
    }
}
