import SwiftUI

/// Adds Asked Questions to the Defense: Work's Prepared Questions, or new ones typed here (they join the Work's
/// questions when the Defense is saved). The sheet stays open while the teacher picks several; Done closes it.
/// A Prepared Question not yet asked can be removed from the Work by swipe, context menu or Edit mode.
struct QuestionBankSheet: View {
    let session: TeacherSession
    let subjectID: UUID
    let workID: UUID
    /// The questions already in the Defense: Prepared ones are shown ticked, typed ones are listed under "Added".
    let asked: [DraftQuestion]
    let add: (DraftQuestion) -> Void
    let perform: (UserMessage.Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var newQuestion = ""
    @State private var removing: PreparedQuestion?
    @State private var actionError: (any Error)?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let questions = shown
        let workName = self.workName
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
                if !added.isEmpty {
                    Section("Added") {
                        ForEach(added) { question in
                            HStack {
                                Text(question.text)
                                Spacer()
                                tick
                            }
                        }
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
                                if isAsked { tick }
                            }
                        }
                        .disabled(isAsked)
                        .swipeActions {
                            if !isAsked {
                                Button("Remove", role: .destructive) { removing = question }
                            }
                        }
                        .contextMenu {
                            if !isAsked {
                                Button("Remove", systemImage: "trash", role: .destructive) { removing = question }
                            }
                        }
                        .deleteDisabled(isAsked)
                    }
                    .onDelete { offsets in
                        removing = offsets.first.map { questions[$0] }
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
                // Edit only while a question can be removed (an asked one cannot); kept while editing so it can end.
                if editMode.isEditing || questions.contains(where: { !askedIDs.contains($0.id) }) {
                    ToolbarItem(placement: .topBarLeading) { EditButton() }
                }
                // While editing, Edit's own Done ends it: a second confirming button would look like the sheet's Done.
                if !editMode.isEditing {
                    ToolbarItem(placement: .confirmationAction) {
                        ConfirmButton(action: { dismiss() }) { Text("Done") }
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .onChange(of: newQuestion) { actionError = nil }
            .questionRemovalConfirmation(workName: workName, removing: $removing, remove: remove)
        }
        .presentationDetents([.medium, .large])
    }

    private var tick: some View {
        Image(systemName: "checkmark")
            .foregroundStyle(.tint)
            .accessibilityLabel("Asked")
    }

    private var askedIDs: Set<UUID> {
        Set(asked.compactMap { question in
            if case .prepared(let id) = question.source { id } else { nil }
        })
    }

    /// Questions typed into the Defense, in the order they were added.
    private var added: [DraftQuestion] {
        asked.filter { if case .typed = $0.source { true } else { false } }
    }

    private var shown: [PreparedQuestion] {
        let all = session.preparedQuestions(subjectID: subjectID, workID: workID)
        let query = trimmed(search)
        guard !query.isEmpty else { return all }
        return all.filter { $0.text.localizedStandardContains(query) }
    }

    private var workName: String {
        session.works(subjectID: subjectID).first { $0.id == workID }?.name ?? ""
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addPrepared(_ question: PreparedQuestion) {
        add(DraftQuestion(source: .prepared(question.id), text: question.text))
    }

    private func addTyped() {
        let text = trimmed(newQuestion)
        guard !text.isEmpty else { return }
        add(DraftQuestion(source: .typed(text), text: text))
        newQuestion = ""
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
