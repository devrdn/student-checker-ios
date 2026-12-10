import Foundation
import Observation
import UIKit

/// Owns the Google account, the session and the network watcher for the running app.
@Observable
final class AppModel {
    let account: GoogleAccount
    /// Nil when the working copy file could not be read; `startupError` says why. The file is never overwritten.
    let session: TeacherSession?
    let store: any WorkingCopyStore
    let startupError: LocalizedStringResource?
    /// The email of a sign-in that just worked; the Subjects screen says so for a few seconds.
    private(set) var signInNotice: String?
    #if DEBUG
    /// The screen the UI tests open (`-UITestOpen <screen>`), set once the seed is in; the root view follows it.
    var debugScreen: UITestScreen?
    #endif
    @ObservationIgnored private var network: NetworkWatcher?
    @ObservationIgnored private var hasRestored = false
    /// True at launch and after the scene went to the background; false while the app stays in the foreground,
    /// including while it is only inactive (Control Center, Google's sign-in sheet, Face ID).
    @ObservationIgnored private var isComingToForeground = true

    init() {
        let clientID = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String
        let account = GoogleAccount(clientID: clientID)
        self.account = account

        let gateway: any SubjectSpreadsheetGateway
        let store: any WorkingCopyStore
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let uiTestSheets = arguments.contains("-UITestFakeGateway") ? InMemorySubjectSpreadsheet() : nil
        if let uiTestSheets {
            gateway = uiTestSheets
            store = InMemoryWorkingCopyStore()
        } else {
            gateway = Self.googleSheets(account: account)
            store = Self.fileStore()
        }
        #else
        gateway = Self.googleSheets(account: account)
        store = Self.fileStore()
        #endif
        self.store = store
        do {
            session = try TeacherSession(gateway: gateway, store: store)
            startupError = nil
        } catch let error as WorkingCopyError {
            session = nil
            startupError = error.message
        } catch {
            session = nil
            startupError = "The saved data could not be read: \(error.localizedDescription)"
        }
        network = NetworkWatcher { [weak self] in self?.session?.networkBecameAvailable() }
        network?.start()

        if let session {
            Task { await session.performHousekeepingIfDue(temporaryDirectory: .temporaryDirectory, cachesDirectory: .cachesDirectory) }
        }
        #if DEBUG
        if let uiTestSheets, let session {
            let goesOffline = arguments.contains("-UITestOffline")
            let screen = arguments.firstIndex(of: "-UITestOpen").flatMap { index in
                arguments.indices.contains(index + 1) ? UITestScreen(rawValue: arguments[index + 1]) : nil
            }
            Task {
                do {
                    try await UITestSeed.seed(session, sheets: uiTestSheets, moreLabs: arguments.contains("-UITestMoreLabs"))
                    if arguments.contains("-UITestSkippedQuestions") { try await UITestSeed.seedSkippedQuestions(session, sheets: uiTestSheets) }
                    if screen == .emptySubject || screen == .studentNoWorks { try await UITestSeed.seedEmptySubject(session) }
                    if screen == .studentNoWorks { try await UITestSeed.seedStudentWithoutWorks(session) }
                    // Offline before the Defenses are recorded, so they stay pending.
                    if goesOffline { uiTestSheets.isOffline = true }
                    if arguments.contains("-UITestDefenses") {
                        try await UITestSeed.seedDefenses(session)
                        // Online, the pushes finish first: a Student with changes waiting cannot be removed.
                        if !goesOffline { await session.waitForPushes() }
                        if arguments.contains("-UITestRemovedStudent") {
                            try await UITestSeed.removePetrovByHand(session, sheets: uiTestSheets)
                        }
                    }
                } catch {
                    fatalError("The UI test data could not be seeded: \(error)")
                }
                debugScreen = screen
                if arguments.contains("-UITestSignInNotice") { showSignInNotice(email: "teacher@example.com") }
            }
        }
        #endif
    }

    private static func googleSheets(account: GoogleAccount) -> GoogleSheetsGateway {
        GoogleSheetsGateway(transport: URLSessionTransport(),
                            accessToken: { forceRefresh in try await account.accessToken(forceRefresh: forceRefresh) },
                            tokenRejected: { token in await account.tokenWasRejected(token) })
    }

    private static func fileStore() -> FileWorkingCopyStore {
        let url = URL.applicationSupportDirectory.appending(path: "WorkingCopy.json")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return FileWorkingCopyStore(url: url)
    }

    func showSignInNotice(email: String) { signInNotice = email }

    func clearSignInNotice() { signInNotice = nil }

    /// Signs the teacher out and stops the sync loop, which could only fail until the next sign-in.
    func signOut() {
        account.signOut()
        session?.stopSyncing()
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
            #if DEBUG
            // The fake gateway never needs the real Google account.
            if ProcessInfo.processInfo.arguments.contains("-UITestFakeGateway") { return }
            #endif
            // The sync does not wait for the restore: its first access token joins the restore in flight.
            let account = account
            Task { await account.restore() }
        }
    }

    /// Call it from the scene-phase handler itself, so that it runs in the order the phases came in. The app keeps
    /// running in the background until the working copy is written.
    func sceneWentToBackground() {
        isComingToForeground = true
        session?.appWentToBackground()
        let store = store
        let backgroundTask = BackgroundTask(name: "Save the working copy")
        Task {
            try? await store.flush()
            backgroundTask.end()
        }
    }
}

/// Asks iOS for time to finish work after the app went to the background; ends when told to or when the time is up.
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
