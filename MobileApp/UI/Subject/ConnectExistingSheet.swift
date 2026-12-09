import SwiftUI

/// Asks for the address or ID of a spreadsheet the teacher already has.
struct ConnectExistingSheet: View {
    /// Connects the Subject; the sheet closes when it returns and shows the failure when it throws.
    let connect: (SpreadsheetID) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var error: UserMessage?
    @State private var isConnecting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Spreadsheet link or ID", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    if let error {
                        Text(error.text)
                            .foregroundStyle(.red)
                    } else {
                        Text("Paste the link from Google Sheets. The Subject's sheets are added to it.")
                    }
                }
            }
            .onChange(of: text) { error = nil }
            .navigationTitle("Use Existing Spreadsheet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isConnecting {
                        ProgressView()
                    } else {
                        Button("Connect", action: submit)
                            .disabled(Self.spreadsheetID(from: text) == nil)
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(isConnecting)
    }

    private func submit() {
        guard let id = Self.spreadsheetID(from: text) else { return }
        isConnecting = true
        error = nil
        Task {
            do {
                try await connect(id)
                dismiss()
            } catch {
                self.error = UserMessage.for(error)
                isConnecting = false
            }
        }
    }

    /// The ID in a pasted address (the path component after `/d/`), or the trimmed text itself when it has no `/d/`.
    /// Nil for empty text.
    static func spreadsheetID(from text: String) -> SpreadsheetID? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let path = trimmed.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? trimmed
        let parts = path.split(separator: "/").map(String.init)
        if let marker = parts.firstIndex(of: "d"), parts.indices.contains(marker + 1) {
            return SpreadsheetID(rawValue: parts[marker + 1])
        }
        return SpreadsheetID(rawValue: trimmed)
    }
}
