import SwiftUI

/// The person icon in the Subjects toolbar: sign in and out, and (in Debug builds) the Google Sheets check.
struct AccountMenu: View {
    let model: AppModel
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
        #if DEBUG
        .sheet(isPresented: $isShowingSheetCheck) {
            SheetCheckView(model: model)
        }
        #endif
    }

    /// Signing out stopped the sync loop, so a successful sign-in starts it again.
    private func signIn() async {
        do {
            try await model.account.signIn()
            model.session?.requestSync()
        } catch {
            // The teacher sees the failure as a banner on the Subject that needs the account.
        }
    }
}
