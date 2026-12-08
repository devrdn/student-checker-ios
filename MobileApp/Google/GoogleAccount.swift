import Foundation
import GoogleSignIn
import Observation
import UIKit

/// The teacher's Google account, through Google Sign-In for iOS. It signs in with access to Google Sheets and hands
/// the Sheets adapter a valid access token for every request.
///
/// Without a client ID in the build (see `docs/setup/google-cloud.md`) it stays `.notConfigured` and never calls
/// Google Sign-In, which raises an Objective-C exception when it is asked to sign in without a configured client.
@Observable final class GoogleAccount {
    enum State: Equatable {
        case notConfigured
        case signedOut
        case signedIn(email: String)
    }

    static let sheetsScope = "https://www.googleapis.com/auth/spreadsheets"

    private(set) var state: State

    /// The restore in flight, awaited by everyone who needs it, so Google Sign-In runs one silent sign-in at a time.
    @ObservationIgnored private var pendingRestore: Task<Void, any Error>?

    /// `clientID` from Bundle.main's "GIDClientID"; empty or missing → .notConfigured and every other call is a no-op.
    init(clientID: String?) {
        guard let clientID, !clientID.isEmpty else {
            state = .notConfigured
            return
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        state = .signedOut
    }

    /// Restores a previous sign-in (no UI).
    ///
    /// When the restore fails for lack of network the state stays `.signedOut`, and `accessToken()` tries again.
    func restore() async {
        guard state != .notConfigured else { return }
        try? await restoreSignIn()
    }

    /// Presents Google's sign-in from the key window's root view controller (or what it presents) with `sheetsScope`.
    /// Returns without a change when the teacher cancels.
    /// Throws GoogleAccountError.sheetsAccessNotGranted (and signs out) when the teacher unticks Sheets access.
    func signIn() async throws {
        guard state != .notConfigured, let presenter = Self.presentingViewController() else { return }
        let result: GIDSignInResult
        do {
            result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter, hint: nil,
                                                               additionalScopes: [Self.sheetsScope])
        } catch GIDSignInError.canceled {
            return
        }
        try adopt(result.user)
    }

    func signOut() {
        guard state != .notConfigured else { return }
        GIDSignIn.sharedInstance.signOut()
        state = .signedOut
    }

    /// A valid access token, refreshed if needed. Throws only `GatewayError`: `.notSignedIn` when signed out or when
    /// Google no longer honours the sign-in (the teacher is then signed out), `.offline` when Google cannot be reached.
    func accessToken() async throws -> String {
        guard state != .notConfigured else { throw GatewayError.notSignedIn }
        if GIDSignIn.sharedInstance.currentUser == nil {
            try await restoreSignIn()
        }
        guard let user = GIDSignIn.sharedInstance.currentUser else { throw GatewayError.notSignedIn }
        do {
            return try await user.refreshTokensIfNeeded().accessToken.tokenString
        } catch {
            throw signingOutIfRevoked(Self.gatewayError(for: error))
        }
    }

    /// Forwards a URL opened by the app to Google Sign-In.
    func handle(_ url: URL) -> Bool {
        guard state != .notConfigured else { return false }
        return GIDSignIn.sharedInstance.handle(url)
    }

    // MARK: Private

    /// Restores the sign-in Google Sign-In keeps in the keychain, refreshing its token if it is about to expire.
    /// Throws `GatewayError` like `accessToken()`.
    private func restoreSignIn() async throws {
        if let pendingRestore {
            return try await pendingRestore.value
        }
        let restore = Task {
            guard GIDSignIn.sharedInstance.hasPreviousSignIn() else {
                state = .signedOut
                throw GatewayError.notSignedIn
            }
            let user: GIDGoogleUser
            do {
                user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
            } catch {
                throw signingOutIfRevoked(Self.gatewayError(for: error))
            }
            do {
                try adopt(user)
            } catch {
                throw GatewayError.notSignedIn
            }
        }
        pendingRestore = restore
        defer { pendingRestore = nil }
        try await restore.value
    }

    /// Signs the user in here when they granted Sheets access; otherwise signs out and throws.
    private func adopt(_ user: GIDGoogleUser) throws {
        guard user.grantedScopes?.contains(Self.sheetsScope) == true else {
            signOut()
            throw GoogleAccountError.sheetsAccessNotGranted
        }
        state = .signedIn(email: user.profile?.email ?? "")
    }

    private func signingOutIfRevoked(_ error: GatewayError) -> GatewayError {
        if error == .notSignedIn {
            signOut()
        }
        return error
    }

    /// What a failed restore or token refresh means for a sync. Network trouble shows up as an `NSURLErrorDomain`
    /// error, possibly wrapped by AppAuth; AppAuth's "server error" is a token endpoint answering with something other
    /// than an OAuth error. Everything else (a revoked or expired grant, a keychain failure) needs a new sign-in.
    private static func gatewayError(for error: any Error) -> GatewayError {
        var current: NSError? = error as NSError
        while let error = current {
            switch (error.domain, error.code) {
            case (NSURLErrorDomain, _), (appAuthGeneralErrorDomain, appAuthNetworkError):
                return .offline
            case (appAuthGeneralErrorDomain, appAuthServerError):
                return .temporarilyUnavailable
            default:
                current = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return .notSignedIn
    }

    /// AppAuth's `OIDGeneralErrorDomain` and its `OIDErrorCodeNetworkError` and `OIDErrorCodeServerError` codes.
    /// GoogleSignIn does not re-export AppAuth, so they are spelled out here.
    private static let appAuthGeneralErrorDomain = "org.openid.appauth.general"
    private static let appAuthNetworkError = -5
    private static let appAuthServerError = -6

    private static func presentingViewController() -> UIViewController? {
        let keyWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

enum GoogleAccountError: Error {
    case sheetsAccessNotGranted
}
