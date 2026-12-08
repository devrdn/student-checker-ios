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

    init() {
        let clientID = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String
        let account = GoogleAccount(clientID: clientID)
        self.account = account

        let url = URL.applicationSupportDirectory.appending(path: "WorkingCopy.json")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = FileWorkingCopyStore(url: url)
        self.store = store
        let gateway = GoogleSheetsGateway(transport: URLSessionTransport(), accessToken: { try await account.accessToken() })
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

    func sceneBecameActive() async {
        if !hasRestored {
            hasRestored = true
            await account.restore()
        }
        session?.appBecameActive()
    }

    func sceneWentToBackground() async {
        session?.appWentToBackground()
        try? await store.flush()
    }
}
