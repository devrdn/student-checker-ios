import AppAuth
import Foundation
import GoogleSignIn
import GTMAppAuth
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
    /// True while an interactive sign-in runs, including while it waits for an earlier flow to end. Restores, at launch
    /// or for a request, do not count: they show no progress. A second sign-in is not queued behind a running one.
    private(set) var isBusy = false

    /// The Google Sign-In flow (silent restore or interactive sign-in) started last. Google Sign-In keeps the completion
    /// of one flow only, so overlapping flows would hand one flow's result to the other and never finish the other;
    /// every new flow waits for this one to end first.
    @ObservationIgnored private var lastFlow: Task<Void, any Error>?
    /// The restore in flight, joined by everyone who needs one meanwhile instead of queueing another.
    @ObservationIgnored private var pendingRestore: Task<Void, any Error>?
    /// The `accessToken(forceRefresh:)` call started last. Every call waits for this one's result before it starts, so
    /// token work runs one call at a time and a forced refresh never overlaps Google Sign-In's own
    /// `refreshTokensIfNeeded`, which keeps a queue of its own that the forced refresh does not join.
    @ObservationIgnored private var lastTokenWork: Task<String, any Error>?
    /// The forced refresh queued or running, shared by every forced call made meanwhile: several requests refused with
    /// a 401 at once need one new token, not one refresh each. No single caller cancels it.
    @ObservationIgnored private var forcedRefresh: Task<String, any Error>?
    /// How many times the teacher signed out. A restore keeps the user it restored only if this did not change while
    /// it ran, so a Sign Out during a restore is not undone by it.
    @ObservationIgnored private var signOuts = 0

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

    /// Presents Google's sign-in from the key window's root view controller (or what it presents) with `sheetsScope`,
    /// once a restore in flight has ended. Returns without a change when the teacher cancels, while another sign-in
    /// runs or waits (a second tap), and when the teacher is signed in by the time earlier flows have ended (a restore
    /// that succeeded meanwhile).
    /// Throws GoogleAccountError.sheetsAccessNotGranted (and signs out) when the teacher unticks Sheets access.
    func signIn() async throws {
        guard state != .notConfigured, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        try await afterEarlierFlows {
            if case .signedIn = self.state { return }
            try await self.presentSignIn()
        }.value
    }

    func signOut() {
        guard state != .notConfigured else { return }
        signOuts += 1
        GIDSignIn.sharedInstance.signOut()
        state = .signedOut
    }

    /// A valid access token, refreshed if needed, or with `forceRefresh` even if it has not expired. Throws
    /// `CancellationError` when the caller was cancelled before its work started, otherwise only `GatewayError`:
    /// `.notSignedIn` when signed out or when Google says the sign-in is dead (the teacher is then signed out),
    /// `.offline` when Google cannot be reached, `.temporarilyUnavailable` for any other failure.
    ///
    /// Calls run one at a time, each after the previous one has ended, whatever its outcome. A caller cancelled while
    /// its work waits for its turn skips that work; later calls still wait for its turn to pass. A forced call made
    /// while a forced refresh is queued or running shares that refresh instead of queueing another.
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard state != .notConfigured else { throw GatewayError.notSignedIn }
        if forceRefresh, let forcedRefresh {
            return try await forcedRefresh.value
        }
        let earlier = lastTokenWork
        let work = Task {
            defer { if forceRefresh { self.forcedRefresh = nil } }
            _ = await earlier?.result
            try Task.checkCancellation()
            return try await self.currentToken(forceRefresh: forceRefresh)
        }
        lastTokenWork = work
        if forceRefresh {
            // Shared from now until it ends, so it is not cancelled with the caller that started it.
            forcedRefresh = work
            return try await work.value
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Signs the teacher out when `token`, an access token Google Sheets refused although it was just refreshed for
    /// it, is still the signed-in user's token. A refusal that arrives after the teacher signed in again, with another
    /// token, changes nothing.
    func tokenWasRejected(_ token: String) {
        guard GIDSignIn.sharedInstance.currentUser?.accessToken.tokenString == token else { return }
        signOut()
    }

    /// Forwards a URL opened by the app to Google Sign-In.
    func handle(_ url: URL) -> Bool {
        guard state != .notConfigured else { return false }
        return GIDSignIn.sharedInstance.handle(url)
    }

    // MARK: Private

    /// The work of one `accessToken(forceRefresh:)` call, which throws like it.
    private func currentToken(forceRefresh: Bool) async throws -> String {
        if GIDSignIn.sharedInstance.currentUser == nil {
            try await restoreSignIn()
        }
        guard let user = GIDSignIn.sharedInstance.currentUser else { throw GatewayError.notSignedIn }
        do {
            if forceRefresh {
                return try await Self.refreshedToken(of: user)
            }
            return try await user.refreshTokensIfNeeded().accessToken.tokenString
        } catch {
            throw signingOutIfRevoked(Self.gatewayError(for: error))
        }
    }

    /// Starts `flow` once every Google Sign-In flow started before it has ended, whatever their outcome.
    private func afterEarlierFlows(_ flow: @escaping @MainActor () async throws -> Void) -> Task<Void, any Error> {
        let earlier = lastFlow
        let task = Task {
            _ = await earlier?.result
            try await flow()
        }
        lastFlow = task
        return task
    }

    private func presentSignIn() async throws {
        guard let presenter = Self.presentingViewController() else { return }
        let result: GIDSignInResult
        do {
            result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter, hint: nil,
                                                               additionalScopes: [Self.sheetsScope])
        } catch GIDSignInError.canceled {
            return
        }
        try adopt(result.user)
    }

    /// Restores the sign-in Google Sign-In keeps in the keychain, refreshing its token if it is about to expire, once
    /// a sign-in in flight has ended. Throws `GatewayError` like `accessToken()`.
    private func restoreSignIn() async throws {
        if let pendingRestore {
            return try await pendingRestore.value
        }
        let signOutsBefore = signOuts
        let restore = afterEarlierFlows {
            // A sign-in that ran first may already have signed the teacher in.
            guard GIDSignIn.sharedInstance.currentUser == nil else { return }
            guard GIDSignIn.sharedInstance.hasPreviousSignIn() else {
                self.state = .signedOut
                throw GatewayError.notSignedIn
            }
            let user: GIDGoogleUser
            do {
                user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
            } catch {
                throw self.signingOutIfRevoked(Self.gatewayError(for: error))
            }
            guard self.signOuts == signOutsBefore else {
                // The teacher signed out while Google Sign-In restored the user and saved it again: forget it again.
                GIDSignIn.sharedInstance.signOut()
                throw GatewayError.notSignedIn
            }
            do {
                try self.adopt(user)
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
        // Decision 6: a Debug build traps at every sign-in and restore, not only at a 401, when an update of Google
        // Sign-In stops handing out the session `refreshedToken(of:)` relies on.
        assert(
            user.fetcherAuthorizer is AuthSession,
            "Google Sign-In no longer hands out a GTMAppAuth AuthSession; check refreshedToken(of:)"
        )
        state = .signedIn(email: user.profile?.email ?? "")
    }

    private func signingOutIfRevoked(_ error: GatewayError) -> GatewayError {
        if error == .notSignedIn {
            signOut()
        }
        return error
    }

    /// Refreshes `user`'s access token although it has not expired, and returns the new one. Google Sign-In refreshes
    /// only a token about to expire, so this goes to the AppAuth state behind the user, which tells the user about the
    /// new token.
    ///
    /// Google Sign-In 10.1 has no public forced refresh, so this reaches into AppAuth and GTMAppAuth, modules that come
    /// with Google Sign-In rather than direct dependencies of the app. They stay transitive on purpose (plan 4,
    /// Decision 6): adding them directly means editing the project file by hand, and Google Sign-In pins the versions
    /// it works with. In exchange a Debug build traps at every sign-in (`adopt(_:)`) and when the fallback below runs, and whoever updates Google Sign-In
    /// must check this path again by hand: that `fetcherAuthorizer` is still an `AuthSession` and that the user still
    /// follows its auth state. If a Release build falls back, a 401 refreshes nothing and the teacher is signed out once.
    private static func refreshedToken(of user: GIDGoogleUser) async throws -> String {
        guard let authState = (user.fetcherAuthorizer as? AuthSession)?.authState else {
            assertionFailure("Google Sign-In no longer hands out a GTMAppAuth AuthSession; check refreshedToken(of:)")
            // Not the GTMAppAuth session Google Sign-In 10 hands out: refresh as far as Google Sign-In lets us.
            return try await user.refreshTokensIfNeeded().accessToken.tokenString
        }
        authState.setNeedsTokenRefresh()
        return try await withCheckedThrowingContinuation { continuation in
            authState.performAction(freshTokens: { accessToken, _, error in
                // On a failed refresh AppAuth hands back the old token with the error: the token Google just refused.
                if let error {
                    continuation.resume(throwing: error)
                } else if let accessToken {
                    continuation.resume(returning: accessToken)
                } else {
                    continuation.resume(throwing: GatewayError.temporarilyUnavailable)
                }
            }, additionalRefreshParameters: authState.lastTokenResponse?.request.additionalParameters)
        }
    }

    /// What a failed restore or token refresh means for a sync. Network trouble shows up as an `NSURLErrorDomain`
    /// error, possibly wrapped by AppAuth; AppAuth's "server error" is a token endpoint answering with something other
    /// than an OAuth error. Only Google saying the grant or the client is no longer valid, or no sign-in in the
    /// keychain, needs a new sign-in; anything else (a keychain failure, an OAuth error that is not about the grant)
    /// may pass, so a later sync tries again.
    private static func gatewayError(for error: any Error) -> GatewayError {
        var current: NSError? = error as NSError
        while let error = current {
            switch (error.domain, error.code) {
            case (NSURLErrorDomain, _), (OIDGeneralErrorDomain, OIDErrorCode.networkError.rawValue):
                return .offline
            case (OIDGeneralErrorDomain, OIDErrorCode.serverError.rawValue):
                return .temporarilyUnavailable
            case (OIDOAuthTokenErrorDomain, let code) where deadGrantCodes.contains(code):
                return .notSignedIn
            case (kGIDSignInErrorDomain, GIDSignInError.Code.hasNoAuthInKeychain.rawValue),
                 (kGIDSignInErrorDomain, GIDSignInError.Code.refreshTokenExpired.rawValue):
                return .notSignedIn
            default:
                current = error.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return .temporarilyUnavailable
    }

    /// The OAuth token errors by which Google says the sign-in is dead: `invalid_grant` (revoked or expired),
    /// `invalid_client` and `unauthorized_client`.
    private static let deadGrantCodes: Set<Int> = [
        OIDErrorCodeOAuthToken.invalidGrant.rawValue,
        OIDErrorCodeOAuthToken.invalidClient.rawValue,
        OIDErrorCodeOAuthToken.unauthorizedClient.rawValue,
    ]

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
