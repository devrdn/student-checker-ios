import SwiftUI

/// What the Defense editor opens on.
enum DefenseEditorMode {
    /// A new Defense; with `focusSearch` the Student search field is focused at once.
    case new(focusSearch: Bool)
    case edit(DefenseRecord)
}

/// Records a new Defense of the pair's Work, or edits a saved one: the Student, the Asked Questions and how they were
/// answered, an optional Grade and a Note. Save stays tappable while something is missing and says what.
struct DefenseEditor: View {
    let model: AppModel
    let session: TeacherSession
    let mode: DefenseEditorMode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var draft: DefenseDraft
    /// The draft as the editor opened; state, like `draft`, so a re-render of PairView (which builds the draft again,
    /// with new question IDs) does not make an untouched edit look changed.
    @State private var original: DefenseDraft
    /// Save was tapped while the draft had a problem: the problem shows at the top until it is fixed.
    @State private var showsProblems = false
    @State private var isSaving = false
    @State private var isShowingBank = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false
    /// A delete is running: Delete and Save wait for it.
    @State private var isDeleting = false
    /// The Subject and Work the Defense belongs to, given by whoever opens the editor. PairView builds a new editor
    /// value whenever it re-renders, so these come from the sheet's request, not from the pair (which a pull may end).
    private let subjectID: UUID?
    private let workID: UUID?
    @State private var actionError: (any Error)?

    init(model: AppModel, session: TeacherSession, mode: DefenseEditorMode, subjectID: UUID?, workID: UUID?) {
        self.model = model
        self.session = session
        self.mode = mode
        self.subjectID = subjectID
        self.workID = workID
        let draft = switch mode {
        case .new: DefenseDraft()
        case .edit(let record):
            DefenseDraft(editing: record, preparedQuestions: subjectID.map { session.preparedQuestions(subjectID: $0, workID: record.workID) } ?? [])
        }
        _original = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Student") {
                    StudentPicker(
                        session: session, subjectID: subjectID, workID: workID,
                        group: session.pair?.group, subgroup: session.pair?.subgroup,
                        studentID: $draft.studentID, editing: editedRecord, focusSearch: focusSearch
                    )
                }
                Section {
                    ForEach($draft.questions) { $question in
                        QuestionRow(question: $question, flagsUnmarked: showsProblems)
                            .swipeActions {
                                Button("Remove", role: .destructive) {
                                    draft.questions.removeAll { $0.id == question.id }
                                }
                            }
                    }
                } header: {
                    Text("Questions")
                } footer: {
                    if draft.questions.isEmpty {
                        Text("Add the questions you ask with + Question below.")
                    }
                }
                Section("Defense Grade") {
                    GradePicker(grade: $draft.grade)
                }
                Section("Note") {
                    TextField("Note", text: $draft.note, prompt: Text("Each line becomes a bullet"), axis: .vertical)
                        .lineLimit(3...)
                }
                if editedRecord != nil {
                    Section {
                        Button("Delete Defense", role: .destructive) { isConfirmingDelete = true }
                            .disabled(isDeleting || isSaving)
                    }
                }
            }
            .navigationTitle(editedRecord == nil ? "New Defense" : "Edit Defense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // Pinned under the title, outside the scrolling form: Save sits in the toolbar, so what keeps it from
            // saving must be on screen wherever the teacher has scrolled to.
            .safeAreaInset(edge: .top, spacing: 0) { messages }
            .safeAreaInset(edge: .bottom) {
                if let subjectID, let workID {
                    addQuestionBar(subjectID: subjectID, workID: workID)
                }
            }
            .sheet(isPresented: $isShowingBank) {
                if let subjectID, let workID {
                    QuestionBankSheet(
                        session: session, subjectID: subjectID, workID: workID, askedIDs: askedPreparedIDs,
                        add: { draft.questions.append($0) }, perform: perform
                    )
                }
            }
            .onChange(of: draft) { actionError = nil }
            .confirmationDialog("Delete this Defense?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Defense", role: .destructive, action: delete)
            } message: {
                if let editedRecord {
                    Text("The Defense of \(editedRecord.studentName) is removed from the Journal.")
                }
            }
            .confirmationDialog("Discard your changes?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        }
        .presentationDetents([.large])
        // A swipe down must not lose marks the teacher has made: Cancel asks first.
        .interactiveDismissDisabled(hasChanges)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            CloseButton(action: cancel)
        }
        ToolbarItem(placement: .confirmationAction) {
            ConfirmButton(action: save) { Image(systemName: "checkmark") }
                .accessibilityLabel(Text(draft.saveLabel))
                .accessibilityIdentifier("saveDefense")
                .disabled(isSaving || isDeleting)
        }
    }

    /// What keeps Save from saving, and a failed save or delete. Content, not a control: no glass.
    @ViewBuilder
    private var messages: some View {
        let problem = showsProblems && !draft.problems.isEmpty
        if problem || actionError != nil || pairHasEnded {
            VStack(alignment: .leading, spacing: 8) {
                if pairHasEnded {
                    Label {
                        Text("This pair has ended because its Work is no longer in the spreadsheet.")
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.subheadline.weight(.semibold))
                }
                if problem {
                    Label {
                        Text(draft.saveLabel)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.subheadline.weight(.semibold))
                }
                if let actionError {
                    ErrorBanner(message: UserMessage.for(actionError), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
        }
    }

    private func addQuestionBar(subjectID: UUID, workID: UUID) -> some View {
        let prepared = session.preparedQuestions(subjectID: subjectID, workID: workID).count
        return FloatingControls {
            Button { isShowingBank = true } label: {
                HStack {
                    Label("Question", systemImage: "plus")
                    if prepared > 0 {
                        Text("· \(prepared) prepared")
                    }
                }
                .font(.headline)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .floatingBar()
            .accessibilityLabel("Add Question")
            .accessibilityValue(prepared > 0 ? Text("\(prepared) prepared") : Text(verbatim: ""))
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    // MARK: Context

    private var editedRecord: DefenseRecord? {
        if case .edit(let record) = mode { record } else { nil }
    }

    private var focusSearch: Bool {
        if case .new(let focusSearch) = mode { focusSearch } else { false }
    }

    /// A new Defense whose pair a pull ended while the editor was open: the draft stays, but cannot be saved.
    private var pairHasEnded: Bool {
        if case .new = mode { session.pair == nil } else { false }
    }

    private var askedPreparedIDs: Set<UUID> {
        Set(draft.questions.compactMap { question in
            if case .prepared(let id) = question.source { id } else { nil }
        })
    }

    /// The Work's Prepared Questions as they are now: a sync may have removed one the draft asked.
    private var knownPreparedIDs: Set<UUID> {
        guard let subjectID, let workID else { return [] }
        return Set(session.preparedQuestions(subjectID: subjectID, workID: workID).map(\.id))
    }

    private var hasChanges: Bool {
        draft != original
    }

    // MARK: Actions

    private func cancel() {
        if hasChanges {
            isConfirmingDiscard = true
        } else {
            dismiss()
        }
    }

    /// Saves on the phone and closes at once; the push to the spreadsheet runs afterwards.
    private func save() {
        actionError = nil
        guard !isDeleting else { return }
        guard !pairHasEnded else {
            AccessibilityNotification.Announcement(String(localized: "This pair has ended because its Work is no longer in the spreadsheet.")).post()
            return
        }
        guard let inputs = draft.inputs(knownPreparedIDs: knownPreparedIDs), let studentID = draft.studentID else {
            showsProblems = true
            AccessibilityNotification.Announcement(String(localized: draft.saveLabel)).post()
            return
        }
        // A new Defense is always recorded on a Subject's Work; only the editor of a saved Defense may lack them.
        let target = subjectID.flatMap { subjectID in workID.map { (subjectID: subjectID, workID: $0) } }
        guard editedRecord != nil || target != nil else { return }
        isSaving = true
        Task {
            do {
                if let editedRecord {
                    _ = try await session.updateDefense(id: editedRecord.id, questions: inputs, grade: draft.grade, note: draft.note)
                } else if let target {
                    _ = try await session.recordDefense(subjectID: target.subjectID, workID: target.workID, studentID: studentID, questions: inputs, grade: draft.grade, note: draft.note)
                }
                actionError = nil
                dismiss()
            } catch {
                actionError = error
            }
            isSaving = false
        }
    }

    private func delete() {
        guard let editedRecord, !isDeleting, !isSaving else { return }
        actionError = nil
        isDeleting = true
        Task {
            do {
                try await session.deleteDefense(id: editedRecord.id)
                actionError = nil
                dismiss()
            } catch {
                actionError = error
            }
            isDeleting = false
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
            if let subjectID, let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
        }
    }
}
