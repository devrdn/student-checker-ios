import SwiftUI

/// One Subject: its spreadsheet, its lists, and the way to start a pair.
struct SubjectView: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isConnecting = false
    @State private var actionError: (any Error)?
    @State private var isConnectingToExisting = false
    @State private var isConfirmingDisconnect = false
    @State private var isConfirmingRemoval = false
    @State private var isStartingPair = false

    var body: some View {
        Group {
            if let subject = session.subjects.first(where: { $0.id == subjectID }) {
                content(for: subject)
            }
        }
    }

    private func content(for subject: Subject) -> some View {
        let isConnected = subject.connection != nil
        let works = session.works(subjectID: subjectID)
        return List {
            if let error = actionError ?? session.syncError(subjectID: subjectID) {
                Section {
                    ErrorBanner(message: UserMessage.for(error), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            Section("Spreadsheet") {
                if let connection = subject.connection {
                    Button("Open in Google Sheets") { openSpreadsheet() }
                    Text(sheetsDescription(of: connection))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Disconnect", role: .destructive) { isConfirmingDisconnect = true }
                } else {
                    Button { connect { try await session.connectToNewSpreadsheet(subjectID: subjectID) } } label: {
                        connectLabel("Create New Spreadsheet")
                    }
                    .disabled(isConnecting)
                    Button { isConnectingToExisting = true } label: {
                        connectLabel("Use Existing Spreadsheet…")
                    }
                    .disabled(isConnecting)
                }
            }
            Section("Lists") {
                NavigationLink(value: Route.students(subjectID)) {
                    LabeledContent("Students", value: session.students(subjectID: subjectID).count.formatted())
                }
                .disabled(!isConnected)
                NavigationLink(value: Route.works(subjectID)) {
                    LabeledContent("Works", value: works.count.formatted())
                }
                .disabled(!isConnected)
            }
            Section {
                Button("Remove from This iPhone", role: .destructive) { isConfirmingRemoval = true }
            }
        }
        .navigationTitle(subject.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            actionError = nil
            // The outcome shows as the Subject's sync error.
            try? await session.refreshSubject(subjectID)
        }
        .safeAreaInset(edge: .bottom) {
            Button { isStartingPair = true } label: {
                Text("Start Pair")
                    .frame(maxWidth: .infinity)
            }
            .primaryActionStyle()
            .accessibilityIdentifier("startPair")
            .disabled(!isConnected || works.isEmpty)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .sheet(isPresented: $isStartingPair) {
            PairSetupSheet(session: session, subjectID: subjectID)
        }
        .sheet(isPresented: $isConnectingToExisting) {
            ConnectExistingSheet { id in
                isConnecting = true
                defer { isConnecting = false }
                actionError = nil
                try await session.connectToExistingSpreadsheet(subjectID: subjectID, spreadsheetID: id)
            }
        }
        .confirmationDialog("Disconnect from the spreadsheet?", isPresented: $isConfirmingDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { disconnect() }
        } message: {
            Text("The spreadsheet stays as it is. This iPhone stops syncing with it.")
        }
        .confirmationDialog("Remove “\(subject.name)” from this iPhone?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { remove() }
        } message: {
            removalMessage()
        }
    }

    private func connectLabel(_ title: LocalizedStringKey) -> some View {
        HStack {
            Text(title)
            if isConnecting {
                Spacer()
                ProgressView()
            }
        }
    }

    private func sheetsDescription(of connection: SpreadsheetConnection) -> LocalizedStringResource {
        if let prefix = connection.sheetPrefix {
            "Sheets prefixed “\(prefix) - ”"
        } else {
            "Sheets: \(SheetKind.allCases.map(\.rawValue).joined(separator: ", "))"
        }
    }

    private func removalMessage() -> Text {
        let pending = session.pendingChangeCount(subjectID: subjectID)
        if pending > 0 {
            if pending == 1 {
                return Text("1 change hasn't reached the spreadsheet and will be lost. The spreadsheet itself isn't touched.")
            }
            return Text("\(pending) changes haven't reached the spreadsheet and will be lost. The spreadsheet itself isn't touched.")
        }
        return Text("The spreadsheet itself isn't touched.")
    }

    private func connect(_ action: @escaping () async throws -> Void) {
        isConnecting = true
        actionError = nil
        Task {
            do {
                try await action()
            } catch {
                actionError = error
            }
            isConnecting = false
        }
    }

    private func disconnect() {
        actionError = nil
        do {
            try session.disconnect(subjectID: subjectID)
        } catch {
            actionError = error
        }
    }

    private func remove() {
        actionError = nil
        let pending = session.pendingChangeCount(subjectID: subjectID)
        do {
            try session.removeSubject(subjectID: subjectID, discardingPendingChanges: pending > 0)
            dismiss()
        } catch {
            actionError = error
        }
    }

    private func openSpreadsheet() {
        if let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
    }

    private func perform(_ action: UserMessage.Action) {
        switch action {
        case .signIn:
            Task {
                do {
                    try await model.account.signIn()
                    actionError = nil
                    session.requestSync()
                } catch {
                    actionError = error
                }
            }
        case .openSpreadsheet:
            openSpreadsheet()
        }
    }
}
