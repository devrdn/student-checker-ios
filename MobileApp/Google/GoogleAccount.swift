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
    /// True while a sign-in or a restore runs, including while it waits for an earlier one to end.
    var isBusy: Bool { runningFlows > 0 }

    private var runningFlows = 0
    /// An interactive sign-in runs or waits for an earlier flow; a second one is not queued behind it.
    @ObservationIgnored private var isSigningIn = false
    /// The Google Sign-In flow (silent restore or interactive sign-in) started last. Google Sign-In keeps the completion
    /// of one flow only, so overlapping flows would hand one flow's result to the other and never finish the other;
    /// every new flow waits for this one to end first.
    @ObservationIgnored private var lastFlow: Task<Void, any Error>?
    /// The restore in flight, joined by everyone who needs one meanwhile instead of queueing another.
    @ObservationIgnored private var pendingRestore: Task<Void, any Error>?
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
        guard state != .notConfigured, !isSigningIn else { return }
        isSigningIn = true
        runningFlows += 1
        defer {
            runningFlows -= 1
            isSigningIn = false
        }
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

    /// A valid access token, refreshed if needed, or with `forceRefresh` even if it has not expired. Throws only
    /// `GatewayError`: `.notSignedIn` when signed out or when Google says the sign-in is dead (the teacher is then
    /// signed out), `.offline` when Google cannot be reached, `.temporarilyUnavailable` for any other failure.
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard state != .notConfigured else { throw GatewayError.notSignedIn }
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

    /// Signs the teacher out: Google Sheets refused an access token that was just refreshed for it.
    func tokenWasRejected() {
        signOut()
    }

    /// Forwards a URL opened by the app to Google Sign-In.
    func handle(_ url: URL) -> Bool {
        guard state != .notConfigured else { return false }
        return GIDSignIn.sharedInstance.handle(url)
    }

    // MARK: Private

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
        runningFlows += 1
        defer { runningFlows -= 1 }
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
    /// with Google Sign-In rather than direct dependencies of the app. Whoever updates Google Sign-In must check this
    /// path again: that `fetcherAuthorizer` is still an `AuthSession` and that the user still follows its auth state.
    private static func refreshedToken(of user: GIDGoogleUser) async throws -> String {
        guard let authState = (user.fetcherAuthorizer as? AuthSession)?.authState else {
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
