import SwiftUI

/// Asks for a Work's name and kind and adds it. A second Individual Work is refused with its message under the form.
struct AddWorkSheet: View {
    let session: TeacherSession
    let subjectID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind = WorkKind.lab
    @State private var error: UserMessage?
    @FocusState private var isNameFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .focused($isNameFocused)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Picker("Kind", selection: $kind) {
                        Text("Lab").tag(WorkKind.lab)
                        Text("Individual Work").tag(WorkKind.individual)
                    }
                } footer: {
                    if let error {
                        Text(error.text)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Add Work")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: add)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: name) { error = nil }
            .onChange(of: kind) { error = nil }
            .onAppear { isNameFocused = true }
        }
        .presentationDetents([.medium])
    }

    private func add() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        error = nil
        Task {
            do {
                _ = try await session.addWork(subjectID: subjectID, name: name, kind: kind)
                dismiss()
            } catch {
                self.error = UserMessage.for(error)
            }
        }
    }
}
