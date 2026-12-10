import SwiftUI

/// The questions the teacher prepared for one Work: add one at the top, remove with a swipe, a context menu or Edit mode (after a confirmation).
struct PreparedQuestionsView: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    let workID: UUID
    @Environment(\.openURL) private var openURL
    @State private var newQuestion = ""
    @State private var removing: PreparedQuestion?
    @State private var actionError: (any Error)?

    var body: some View {
        let questions = session.preparedQuestions(subjectID: subjectID, workID: workID)
        let workName = session.works(subjectID: subjectID).first { $0.id == workID }?.name ?? ""
        List {
            if let actionError {
                Section {
                    ErrorBanner(message: UserMessage.for(actionError), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            Section {
                HStack {
                    TextField("New question", text: $newQuestion)
                        .submitLabel(.done)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(newQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Section {
                ForEach(questions) { question in
                    Text(question.text)
                        .swipeActions {
                            Button("Remove", role: .destructive) { removing = question }
                        }
                        .contextMenu {
                            Button("Remove", systemImage: "trash", role: .destructive) { removing = question }
                        }
                }
                .onDelete { offsets in
                    removing = offsets.first.map { questions[$0] }
                }
            } footer: {
                if questions.isEmpty {
                    Text("Questions you prepare here are offered while you record a defense of this Work.")
                }
            }
        }
        .navigationTitle(workName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !questions.isEmpty {
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
        .onChange(of: newQuestion) { actionError = nil }
        .questionRemovalConfirmation(workName: workName, removing: $removing, remove: remove)
    }

    /// The title of the confirmation before a Prepared Question leaves its Work: "Remove “What is a cookie?” from
    /// Lab 1?". A long question is cut at a word, so the title stays short.
    static func removalTitle(question: String, workName: String) -> String {
        let limit = 36
        var text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > limit {
            let head = text.prefix(limit)
            let cut = head.lastIndex(of: " ").map { head[..<$0] } ?? head
            text = cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
        }
        if workName.isEmpty { return String(localized: "Remove “\(text)”?") }
        return String(localized: "Remove “\(text)” from \(workName)?")
    }

    private func add() {
        actionError = nil
        let text = newQuestion
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task {
            do {
                _ = try await session.addPreparedQuestion(subjectID: subjectID, workID: workID, text: text)
                actionError = nil
                newQuestion = ""
            } catch {
                actionError = error
            }
        }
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
            if let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
        }
    }
}

extension View {
    /// Asks before the question in `removing` leaves the Work, naming it. A centred alert rather than a dialog: the
    /// question can be removed from Edit mode, and a dialog attached to its row does not present from there, while one
    /// attached to the list points its arrow at whichever row is near the top.
    func questionRemovalConfirmation(workName: String, removing: Binding<PreparedQuestion?>,
                                     remove: @escaping (PreparedQuestion) -> Void) -> some View {
        alert(
            Text(verbatim: removing.wrappedValue.map { PreparedQuestionsView.removalTitle(question: $0.text, workName: workName) } ?? ""),
            isPresented: Binding(get: { removing.wrappedValue != nil }, set: { if !$0 { removing.wrappedValue = nil } }),
            presenting: removing.wrappedValue
        ) { question in
            Button("Remove", role: .destructive) { remove(question) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Defenses that already asked it keep it.")
        }
    }
}
