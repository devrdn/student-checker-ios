import SwiftUI

/// Asks for a Student's name, Group and optional Subgroup and adds them. Errors show under the name.
struct AddStudentSheet: View {
    let session: TeacherSession
    let subjectID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var fullName = ""
    @State private var group = ""
    @State private var subgroup = ""
    @State private var error: UserMessage?
    /// The error is about the Group, so it shows under the Group fields rather than under the name.
    @State private var errorIsAboutGroup = false
    @State private var isAdding = false
    @FocusState private var isNameFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Full Name", text: $fullName)
                        .focused($isNameFocused)
                        .textInputAutocapitalization(.words)
                } footer: {
                    if let error, !errorIsAboutGroup {
                        Text(error.text)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    GroupFields(group: $group, existingGroups: session.groups(subjectID: subjectID))
                    TextField("Subgroup (optional)", text: $subgroup)
                        .autocorrectionDisabled()
                } footer: {
                    if let error, errorIsAboutGroup {
                        Text(error.text)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Student")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(isAdding || fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: fullName) { error = nil }
            .onChange(of: group) { error = nil }
            .onChange(of: subgroup) { error = nil }
            .onChange(of: error?.text) {
                if let error { AccessibilityNotification.Announcement(String(localized: error.text)).post() }
            }
            .onAppear { isNameFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        error = nil
        Task {
            do {
                _ = try await session.addStudent(subjectID: subjectID, fullName: fullName, group: group, subgroup: subgroup)
                dismiss()
            } catch {
                self.error = UserMessage.for(error)
                errorIsAboutGroup = (error as? TeacherSessionError) == .emptyGroup
                isAdding = false
            }
        }
    }
}
