import SwiftUI

/// Adds a Student for every line of pasted names, all in one Group and Subgroup. After an import the sheet says how
/// many were added and stays open.
struct ImportStudentsSheet: View {
    let session: TeacherSession
    let subjectID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var group = ""
    @State private var subgroup = ""
    @State private var names = ""
    @State private var error: UserMessage?
    @State private var addedCount: Int?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    GroupFields(group: $group, existingGroups: session.groups(subjectID: subjectID))
                    TextField("Subgroup (optional)", text: $subgroup)
                        .autocorrectionDisabled()
                }
                Section {
                    TextEditor(text: $names)
                        .frame(minHeight: 160)
                        .textInputAutocapitalization(.words)
                        .accessibilityLabel("Full names")
                } header: {
                    Text("One full name per line")
                } footer: {
                    footer
                }
            }
            .navigationTitle("Import List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(addedCount == nil ? "Cancel" : "Done") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import", action: importList)
                        .disabled(names.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isGroupBlank)
                }
            }
            // Emptying the names after an import must keep its result on screen.
            .onChange(of: names) { if !names.isEmpty { clearResult() } }
            .onChange(of: group) { clearResult() }
            .onChange(of: subgroup) { clearResult() }
            .onChange(of: error?.text) {
                if let error { AccessibilityNotification.Announcement(String(localized: error.text)).post() }
            }
            .onChange(of: addedCount) {
                if let addedCount { AccessibilityNotification.Announcement(String(localized: Self.resultText(addedCount))).post() }
            }
        }
        .presentationDetents([.large])
    }

    private var isGroupBlank: Bool {
        group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var footer: some View {
        if isGroupBlank && addedCount == nil && error == nil {
            Text("Enter a Group first.")
        } else if let error {
            Text(error.text)
                .foregroundStyle(.red)
        } else if let addedCount {
            Text(Self.resultText(addedCount))
        }
    }

    private static func resultText(_ count: Int) -> LocalizedStringResource {
        switch count {
        case 0: "No new Students. Names already in this Group are skipped."
        case 1: "Added 1 Student"
        default: "Added \(count) Students"
        }
    }

    private func clearResult() {
        error = nil
        addedCount = nil
    }

    private func importList() {
        clearResult()
        Task {
            do {
                let added = try await session.importStudents(subjectID: subjectID, fullNames: names, group: group, subgroup: subgroup)
                names = ""
                addedCount = added.count
            } catch {
                self.error = UserMessage.for(error)
            }
        }
    }
}
