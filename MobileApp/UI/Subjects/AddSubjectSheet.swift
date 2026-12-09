import SwiftUI

/// Asks for a name and creates the Subject. Errors show under the field.
struct AddSubjectSheet: View {
    let session: TeacherSession
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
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
                        .onSubmit(create)
                } footer: {
                    if let error {
                        Text(error.text)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("New Subject")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: name) { error = nil }
            .onAppear { isNameFocused = true }
        }
        .presentationDetents([.medium])
    }

    private func create() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try session.createSubject(name: name)
            dismiss()
        } catch {
            self.error = UserMessage.for(error)
        }
    }
}
