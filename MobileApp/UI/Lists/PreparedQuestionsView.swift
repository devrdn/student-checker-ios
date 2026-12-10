import SwiftUI

/// The questions the teacher prepared for one Work: add one at the top, remove with a swipe, a context menu or Edit mode (after a confirmation).
/// Below them, the Subject's rows of the Questions sheet the last pull could not use, with the reason; "Load from Google
/// Sheets" and pull to refresh load the spreadsheet at once.
struct PreparedQuestionsView: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    let workID: UUID
    @Environment(\.openURL) private var openURL
    @State private var newQuestion = ""
    @State private var removing: PreparedQuestion?
    @State private var actionError: (any Error)?
    @State private var isLoading = false

    var body: some View {
        let questions = session.preparedQuestions(subjectID: subjectID, workID: workID)
        let workName = session.works(subjectID: subjectID).first { $0.id == workID }?.name ?? ""
        let skippedRows = session.skippedQuestionRows(subjectID: subjectID)
        let connection = session.subjects.first { $0.id == subjectID }?.connection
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
            if !skippedRows.isEmpty {
                Section {
                    ForEach(skippedRows, id: \.rowNumber) { row in
                        Label {
                            Text(verbatim: Self.skippedRowText(row))
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                } header: {
                    Text("Not loaded from Google Sheets")
                } footer: {
                    if let connection {
                        Text(verbatim: Self.skippedRowsFooter(connection))
                    }
                }
            }
        }
        .navigationTitle(workName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !questions.isEmpty {
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    Task { await load() }
                } label: {
                    if isLoading {
                        Label { Text("Load from Google Sheets") } icon: { ProgressView() }
                    } else {
                        Label("Load from Google Sheets", systemImage: "arrow.down.circle")
                    }
                }
                .disabled(isLoading || session.spreadsheetURL(subjectID: subjectID) == nil)
            }
        }
        .refreshable { await load() }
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

    /// What the Prepared Questions screen says about a row of the Questions sheet the app could not use.
    static func skippedRowText(_ row: SkippedQuestionRow) -> String {
        let number = row.rowNumber
        switch row.reason {
        case .noText: return String(localized: "Row \(number): the Text column is empty.")
        case .noWork: return String(localized: "Row \(number): no Work is given.")
        case .unknownWork(let name): return String(localized: "Row \(number): no Work is named “\(name)”.")
        case .removedWork: return String(localized: "Row \(number): its Work is no longer in the Works sheet.")
        }
    }

    /// Where the teacher fixes the skipped rows: the connection's Questions sheet by its title, and how to show it when
    /// it is hidden (the service sheets of a connection made since version 3).
    static func skippedRowsFooter(_ connection: SpreadsheetConnection) -> String {
        let title = connection.title(of: .questions)
        switch connection.titleStyle {
        case .joined:
            return String(localized: "Fix these rows in the hidden sheet “\(title)” (View › Hidden sheets in Google Sheets), then load again.")
        case .spaced:
            return String(localized: "Fix these rows in the sheet “\(title)”, then load again.")
        }
    }

    /// Loads the Subject's lists from its spreadsheet now; a failure shows in the banner.
    private func load() async {
        actionError = nil
        isLoading = true
        defer { isLoading = false }
        do {
            try await session.refreshSubject(subjectID)
        } catch {
            actionError = error
        }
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
