import SwiftUI

/// The questions the teacher prepared for one Work: add one at the top, swipe to delete.
struct PreparedQuestionsView: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    let workID: UUID
    @Environment(\.openURL) private var openURL
    @State private var newQuestion = ""
    @State private var actionError: (any Error)?

    var body: some View {
        let questions = session.preparedQuestions(subjectID: subjectID, workID: workID)
        List {
            if let actionError {
                Section {
                    ErrorBanner(message: UserMessage.for(actionError), perform: perform)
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
                            Button("Delete", role: .destructive) { remove(question) }
                        }
                }
            } footer: {
                if questions.isEmpty {
                    Text("Questions you prepare here are offered while you record a defense of this Work.")
                }
            }
        }
        .navigationTitle(session.works(subjectID: subjectID).first { $0.id == workID }?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: newQuestion) { actionError = nil }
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
