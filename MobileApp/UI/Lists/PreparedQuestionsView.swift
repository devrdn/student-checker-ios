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
        .navigationTitle(session.works(subjectID: subjectID).first { $0.id == workID }?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !questions.isEmpty {
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
        }
        .onChange(of: newQuestion) { actionError = nil }
        .confirmationDialog("Remove this question from the Work?", isPresented: isConfirmingRemoval, titleVisibility: .visible, presenting: removing) { question in
            Button("Remove", role: .destructive) { remove(question) }
        } message: { _ in
            Text("Defenses that already asked it keep it.")
        }
    }

    private var isConfirmingRemoval: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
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
