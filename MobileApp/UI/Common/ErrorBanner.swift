import SwiftUI

/// A failure the teacher should know about, with the action that may fix it. It sits on the content layer (no glass,
/// no material) and draws no background of its own: put it in a list row, or give it the grouped background.
struct ErrorBanner: View {
    let message: UserMessage
    /// A Google sign-in or restore is running: Sign In shows progress and cannot be tapped again.
    var isSigningIn = false
    let perform: (UserMessage.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(message.text)
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.subheadline)
            if let action = message.action {
                let isWaiting = action == .signIn && isSigningIn
                Button { perform(action) } label: {
                    HStack(spacing: 8) {
                        switch action {
                        case .signIn: Text("Sign In")
                        case .openSpreadsheet: Text("Open Spreadsheet")
                        }
                        if isWaiting {
                            ProgressView()
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(isWaiting)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    List {
        ErrorBanner(message: UserMessage.for(GatewayError.sheetNotFound("Journal"))) { _ in }
        ErrorBanner(message: UserMessage.for(GatewayError.offline)) { _ in }
        ErrorBanner(message: UserMessage.for(GatewayError.notSignedIn), isSigningIn: true) { _ in }
    }
}
