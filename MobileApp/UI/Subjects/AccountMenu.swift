import SwiftUI

/// The person icon in the Subjects toolbar: sign in and out, the "Sync Automatically" switch, and (in Debug builds)
/// the Google Sheets check.
struct AccountMenu: View {
    let model: AppModel
    /// A sign-in from this menu failed; shown as an alert, since no Subject's banner is on screen here.
    @State private var signInError: (any Error)?
    #if DEBUG
    @State private var isShowingSheetCheck = false
    #endif

    var body: some View {
        let account = model.account
        Group {
            if account.isBusy {
                ProgressView()
                    .accessibilityLabel("Signing in")
            } else {
                Menu {
                    switch account.state {
                    case .notConfigured:
                        Button("Google sign-in isn't set up") {}
                            .disabled(true)
                    case .signedOut:
                        Button("Sign In with Google") {
                            Task { await signIn() }
                        }
                    case .signedIn(let email):
                        Button(email) {}
                            .disabled(true)
                        Button("Sign Out") { model.signOut() }
                    }
                    if account.state != .notConfigured, let session = model.session {
                        Divider()
                        Toggle("Sync Automatically", isOn: syncsAutomatically(session))
                    }
                    #if DEBUG
                    Divider()
                    Button("Google Sheets Check") { isShowingSheetCheck = true }
                    #endif
                } label: {
                    Image(systemName: "person.crop.circle")
                }
                .accessibilityLabel("Account")
            }
        }
        .alert("Couldn't sign in", isPresented: isShowingSignInError, presenting: signInError.map { UserMessage.for($0) }) { message in
            if message.action == .signIn {
                Button("Sign In") { Task { await signIn() } }
            }
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message.text)
        }
        #if DEBUG
        .sheet(isPresented: $isShowingSheetCheck) {
            SheetCheckView(model: model)
        }
        #endif
    }

    private func syncsAutomatically(_ session: TeacherSession) -> Binding<Bool> {
        Binding(get: { session.syncsAutomatically }, set: { session.setSyncsAutomatically($0) })
    }

    private var isShowingSignInError: Binding<Bool> {
        Binding(get: { signInError != nil }, set: { if !$0 { signInError = nil } })
    }

    /// Signing out stopped the sync loop, so a successful sign-in starts it again while automatic sync is on.
    private func signIn() async {
        signInError = nil
        do {
            try await model.account.signIn()
            model.session?.requestSync()
        } catch {
            signInError = error
        }
    }
}
