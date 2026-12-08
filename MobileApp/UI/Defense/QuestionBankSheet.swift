import SwiftUI

/// Adds an Asked Question to the Defense: one of the Work's Prepared Questions, or a new one typed here (it joins the
/// Work's questions when the Defense is saved). Swiping a Prepared Question away removes it from the Work.
struct QuestionBankSheet: View {
    let session: TeacherSession
    let subjectID: UUID
    let workID: UUID
    /// The Prepared Questions already in the Defense: shown ticked, and kept in the bank while the draft uses them.
    let askedIDs: Set<UUID>
    let add: (DraftQuestion) -> Void
    let perform: (UserMessage.Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var newQuestion = ""
    @State private var removing: PreparedQuestion?
    @State private var actionError: (any Error)?

    var body: some View {
        let questions = shown
        NavigationStack {
            List {
                if let actionError {
                    Section {
                        ErrorBanner(message: UserMessage.for(actionError), perform: perform)
                    }
                }
                Section {
                    HStack {
                        TextField("Type a new question", text: $newQuestion)
                            .submitLabel(.done)
                            .onSubmit(addTyped)
                        Button("Add", action: addTyped)
                            .buttonStyle(.borderless)
                            .disabled(trimmed(newQuestion).isEmpty)
                    }
                }
                Section("Prepared") {
                    ForEach(questions) { question in
                        let isAsked = askedIDs.contains(question.id)
                        Button { addPrepared(question) } label: {
                            HStack {
                                Text(question.text)
                                    .foregroundStyle(Color.primary)
                                Spacer()
                                if isAsked {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityLabel("Asked")
                                }
                            }
                        }
                        .disabled(isAsked)
                        .swipeActions {
                            if !isAsked {
                                Button("Remove", role: .destructive) { removing = question }
                            }
                        }
                    }
                    if questions.isEmpty {
                        Text(search.isEmpty ? "No prepared questions for this Work yet." : "No questions match “\(search)”")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: Text("Search questions"))
            .navigationTitle("Add Question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Cancel")
                }
            }
            .onChange(of: newQuestion) { actionError = nil }
            .confirmationDialog("Remove this question from the Work?", isPresented: isConfirmingRemoval, titleVisibility: .visible, presenting: removing) { question in
                Button("Remove", role: .destructive) { remove(question) }
            } message: { _ in
                Text("Defenses that already asked it keep it.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var shown: [PreparedQuestion] {
        let all = session.preparedQuestions(subjectID: subjectID, workID: workID)
        let query = trimmed(search)
        guard !query.isEmpty else { return all }
        return all.filter { $0.text.localizedStandardContains(query) }
    }

    private var isConfirmingRemoval: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addPrepared(_ question: PreparedQuestion) {
        add(DraftQuestion(source: .prepared(question.id), text: question.text))
        dismiss()
    }

    private func addTyped() {
        let text = trimmed(newQuestion)
        guard !text.isEmpty else { return }
        add(DraftQuestion(source: .typed(text), text: text))
        dismiss()
    }

    private func remove(_ question: PreparedQuestion) {
        actionError = nil
        Task {
            do {
                try await session.removePreparedQuestion(subjectID: subjectID, questionID: question.id)
                actionError = nil
            } catch {
                actionError = error
            }
        }
    }
}
