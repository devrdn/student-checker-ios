import SwiftUI

/// What the Defense editor opens on. The Student and the Work are always fixed: chosen on the roster (or on a saved
/// Defense), never in the editor.
enum DefenseEditorMode {
    /// A new Defense of the Student on the Work.
    case new(studentID: UUID, workID: UUID)
    case edit(DefenseRecord)
}

/// A request to present the Defense editor as a sheet.
struct EditorRequest: Identifiable {
    let id = UUID()
    let mode: DefenseEditorMode
    /// The editor opens with its question bank already open (the DEBUG launch path `-UITestOpen bank`).
    var opensQuestionBank = false
}

/// Records a new Defense of a Student on a Work, or edits a saved one: the Asked Questions and how they were
/// answered, an optional Grade and a Note. Save stays tappable while something is missing and says what.
struct DefenseEditor: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    /// A new Defense, or the saved one being edited; an earlier attempt tapped in the editor takes its place.
    @State private var mode: DefenseEditorMode
    /// The editor began as a new Defense: after the teacher opens an earlier attempt, Other Attempts offers the new
    /// one again.
    private let beganAsNew: Bool
    private let studentID: UUID
    private let workID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: DefenseDraft
    /// The draft as the editor opened; state, like `draft`, so a re-render of the presenting screen (which builds the
    /// draft again, with new question IDs) does not make an untouched edit look changed.
    @State private var original: DefenseDraft
    /// The Work's name, the Student's name and their Group as the editor opened: a pull may remove the Student or
    /// the Work while the draft is open, and the editor still says whose Defense it is.
    @State private var workName: String
    @State private var studentName: String
    @State private var groups: String?
    /// Save was tapped while the draft had a problem: the problem shows at the top until it is fixed.
    @State private var showsProblems = false
    @State private var isSaving = false
    @State private var isShowingBank = false
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false
    /// An earlier attempt the teacher tapped while the draft has changes: it opens once they agree to discard them.
    @State private var attemptToOpen: DefenseRecord?
    /// The teacher tapped the new attempt while the draft has changes: it starts once they agree to discard them.
    @State private var isConfirmingNewAttempt = false
    /// A delete is running: Delete and Save wait for it.
    @State private var isDeleting = false
    @State private var actionError: (any Error)?

    /// Called once the Defense is saved on the phone, as the editor closes.
    private let onSaved: () -> Void

    init(model: AppModel, session: TeacherSession, subjectID: UUID, mode: DefenseEditorMode, opensQuestionBank: Bool = false,
         onSaved: @escaping () -> Void = {}) {
        self.model = model
        self.session = session
        self.subjectID = subjectID
        _mode = State(initialValue: mode)
        self.onSaved = onSaved
        _isShowingBank = State(initialValue: opensQuestionBank)
        let studentID: UUID, workID: UUID, draft: DefenseDraft, savedName: String?
        switch mode {
        case .new(let student, let work):
            (studentID, workID, savedName) = (student, work, nil)
            draft = DefenseDraft(studentID: student)
            beganAsNew = true
        case .edit(let record):
            (studentID, workID, savedName) = (record.studentID, record.workID, record.studentName)
            draft = DefenseDraft(editing: record, preparedQuestions: session.preparedQuestions(subjectID: subjectID, workID: record.workID))
            beganAsNew = false
        }
        self.studentID = studentID
        self.workID = workID
        _original = State(initialValue: draft)
        _draft = State(initialValue: draft)

        let student = session.students(subjectID: subjectID).first { $0.id == studentID }
            ?? session.removedStudents(subjectID: subjectID).first { $0.id == studentID }
        let name = [student?.fullName, savedName].compactMap { $0 }.first { !$0.isEmpty }
        _studentName = State(initialValue: name ?? String(localized: "Removed Student"))
        _groups = State(initialValue: student.flatMap { $0.group.isEmpty && $0.subgroup == nil ? nil : GroupChoice(group: $0.group, subgroup: $0.subgroup).label })
        let work = session.works(subjectID: subjectID).first { $0.id == workID }
        _workName = State(initialValue: work?.name ?? String(localized: "Removed Work"))
    }

    var body: some View {
        let earlierAttempts = earlierAttempts
        NavigationStack {
            Form {
                Section("Student") {
                    EditorHeader(studentName: studentName, groups: groups,
                                 modeLine: modeLine(attemptsBefore: earlierAttempts.count), isNew: editedRecord == nil)
                }
                let offersNewAttempt = beganAsNew && editedRecord != nil
                if !earlierAttempts.isEmpty || offersNewAttempt {
                    Section(editedRecord == nil ? "Earlier Attempts" : "Other Attempts") {
                        ForEach(earlierAttempts) { record in
                            attemptButton(record)
                        }
                        if offersNewAttempt {
                            // Every saved attempt is listed here or edited, so the new one comes after all of them.
                            newAttemptButton(attempt: earlierAttempts.count + 2)
                        }
                    }
                }
                Section {
                    ForEach($draft.questions) { $question in
                        QuestionRow(question: $question, flagsUnmarked: showsProblems, remove: isReadOnly ? nil : { removeQuestion(question.id) })
                            .disabled(isReadOnly)
                            .swipeActions {
                                // A disabled row still swipes: a read-only draft offers nothing to remove.
                                if !isReadOnly {
                                    Button("Remove", role: .destructive) { removeQuestion(question.id) }
                                }
                            }
                    }
                } header: {
                    Text("Questions")
                } footer: {
                    if draft.questions.isEmpty {
                        Text("Add the questions you ask with + Question below, or just give a Defense Grade.")
                    }
                }
                Section("Defense Grade") {
                    GradePicker(grade: $draft.grade)
                        .disabled(isReadOnly)
                }
                Section("Note") {
                    TextField("Note", text: $draft.note, prompt: Text("Each line becomes a bullet"), axis: .vertical)
                        .lineLimit(3...)
                        .disabled(isReadOnly)
                }
                if let editedRecord, workIsListed {
                    Section {
                        Button("Delete Defense", role: .destructive) { isConfirmingDelete = true }
                            .disabled(isDeleting || isSaving)
                            // On the button, so the dialog points at it and names the attempt.
                            .confirmationDialog(Text(verbatim: AttemptRow.deleteTitle(attempt: editedRecord.attempt, workName: workName)),
                                                isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                                Button("Delete Defense", role: .destructive, action: delete)
                            } message: {
                                Text("The Defense of \(studentName) is removed from the Journal.")
                            }
                    }
                }
            }
            .navigationTitle(workName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // Pinned under the title, outside the scrolling form: Save sits in the toolbar, so what keeps it from
            // saving must be on screen wherever the teacher has scrolled to.
            .safeAreaInset(edge: .top, spacing: 0) { messages }
            .safeAreaInset(edge: .bottom) {
                if !isReadOnly { addQuestionBar }
            }
            .sheet(isPresented: $isShowingBank) {
                QuestionBankSheet(
                    session: session, subjectID: subjectID, workID: workID, asked: draft.questions,
                    add: { draft.questions.append($0) }, perform: perform
                )
            }
            .onChange(of: draft) { actionError = nil }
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
        if !isReadOnly {
            ToolbarItem(placement: .confirmationAction) {
                ConfirmButton(action: save) { Image(systemName: "checkmark") }
                    .accessibilityLabel(Text(draft.saveLabel))
                    .accessibilityIdentifier("saveDefense")
                    .disabled(isSaving || isDeleting)
            }
        }
    }

    /// Why Save cannot save (the Student or Work left the spreadsheet, or the draft has a problem), and a failed save
    /// or delete. Content, not a control: no glass.
    @ViewBuilder
    private var messages: some View {
        let problem = showsProblems && !draft.problems.isEmpty
        let unlisted = unlisted
        if problem || actionError != nil || unlisted != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let unlisted {
                    warning(unlisted)
                }
                if problem {
                    warning(draft.saveLabel)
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

    private func warning(_ text: LocalizedStringResource) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
        }
        .font(.subheadline.weight(.semibold))
    }

    /// An earlier attempt of the Student on the Work: tapping it opens that attempt here for editing, so a mark just
    /// saved wrong is fixed without starting yet another attempt.
    private func attemptButton(_ record: DefenseRecord) -> some View {
        Button { open(record) } label: {
            HStack(spacing: 8) {
                AttemptRow(record: record, timeZone: session.timeZone)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this attempt")
        .confirmationDialog("Discard your changes?", isPresented: Binding(get: { attemptToOpen?.id == record.id },
                                                                          set: { if !$0 { attemptToOpen = nil } }),
                            titleVisibility: .visible) {
            Button("Discard and Open Attempt \(record.attempt)", role: .destructive) { switchTo(record) }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    /// The new attempt the editor began with, offered again once the teacher opened a saved one: a mistaken tap on
    /// an earlier attempt is undone here, under the same discard rule.
    private func newAttemptButton(attempt: Int) -> some View {
        Button(action: openNewAttempt) {
            HStack(spacing: 8) {
                Label {
                    Text(verbatim: EditorHeader.modeLine(isNew: true, attempt: attempt, date: ""))
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "plus.circle.fill")
                        .foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Starts the new attempt")
        .confirmationDialog("Discard your changes?", isPresented: $isConfirmingNewAttempt, titleVisibility: .visible) {
            Button("Discard and Start Attempt \(attempt)", role: .destructive) { startNewAttempt() }
            Button("Keep Editing", role: .cancel) {}
        }
    }

    private func modeLine(attemptsBefore: Int) -> String {
        if let editedRecord {
            return EditorHeader.modeLine(isNew: false, attempt: editedRecord.attempt,
                                         date: AttemptRow.dateText(of: editedRecord, timeZone: session.timeZone))
        }
        return EditorHeader.modeLine(isNew: true, attempt: attemptsBefore + 1, date: "")
    }

    private var addQuestionBar: some View {
        let prepared = session.preparedQuestions(subjectID: subjectID, workID: workID).count
        return FloatingControls {
            Button { isShowingBank = true } label: {
                HStack {
                    Label("Question", systemImage: "plus")
                    // At accessibility sizes the count would wrap mid-word; VoiceOver still hears it.
                    if prepared > 0, !typeSize.isAccessibilitySize {
                        Text("· \(prepared) prepared")
                    }
                }
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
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

    /// The Student's other Defenses of the Work, oldest first.
    private var earlierAttempts: [DefenseRecord] {
        session.previousDefenses(subjectID: subjectID, studentID: studentID, workID: workID).filter { $0.id != editedRecord?.id }
    }

    /// Set while the Student or the Work is no longer in the spreadsheet (a pull removed it): nothing can be saved.
    private var unlisted: LocalizedStringResource? {
        if !session.students(subjectID: subjectID).contains(where: { $0.id == studentID }) {
            return "This Student is no longer in the spreadsheet."
        }
        if !session.works(subjectID: subjectID).contains(where: { $0.id == workID }) {
            return "This Work is no longer in the spreadsheet."
        }
        return nil
    }

    /// The Student or the Work left the spreadsheet: the Defense can be read, not changed (Delete Defense stays while
    /// the Work is listed).
    private var isReadOnly: Bool { unlisted != nil }

    private var workIsListed: Bool {
        session.works(subjectID: subjectID).contains { $0.id == workID }
    }

    /// The Work's Prepared Questions as they are now: a sync may have removed one the draft asked.
    private var knownPreparedIDs: Set<UUID> {
        Set(session.preparedQuestions(subjectID: subjectID, workID: workID).map(\.id))
    }

    private var hasChanges: Bool {
        draft != original
    }

    // MARK: Actions

    private func removeQuestion(_ id: UUID) {
        guard !isReadOnly else { return }
        draft.questions.removeAll { $0.id == id }
    }

    /// Opens an earlier attempt in place of the draft, after asking when the draft has changes.
    private func open(_ record: DefenseRecord) {
        if hasChanges {
            attemptToOpen = record
        } else {
            switchTo(record)
        }
    }

    private func switchTo(_ record: DefenseRecord) {
        replaceDraft(mode: .edit(record),
                     with: DefenseDraft(editing: record, preparedQuestions: session.preparedQuestions(subjectID: subjectID, workID: record.workID)))
    }

    /// Goes back to the new attempt the editor began with, after asking when the draft has changes.
    private func openNewAttempt() {
        if hasChanges {
            isConfirmingNewAttempt = true
        } else {
            startNewAttempt()
        }
    }

    private func startNewAttempt() {
        replaceDraft(mode: .new(studentID: studentID, workID: workID), with: DefenseDraft(studentID: studentID))
    }

    private func replaceDraft(mode: DefenseEditorMode, with opened: DefenseDraft) {
        attemptToOpen = nil
        isConfirmingNewAttempt = false
        showsProblems = false
        actionError = nil
        self.mode = mode
        original = opened
        draft = opened
    }

    private func cancel() {
        if hasChanges {
            isConfirmingDiscard = true
        } else {
            dismiss()
        }
    }

    /// Saves on the phone and closes at once; the push to the spreadsheet runs afterwards. While the Student or the
    /// Work is gone from the spreadsheet it saves nothing and says why (the message is already pinned on screen).
    private func save() {
        actionError = nil
        guard !isDeleting else { return }
        if let unlisted {
            AccessibilityNotification.Announcement(String(localized: unlisted)).post()
            return
        }
        guard let inputs = draft.inputs(knownPreparedIDs: knownPreparedIDs) else {
            showsProblems = true
            AccessibilityNotification.Announcement(String(localized: draft.saveLabel)).post()
            return
        }
        isSaving = true
        Task {
            do {
                if let editedRecord {
                    _ = try await session.updateDefense(id: editedRecord.id, questions: inputs, grade: draft.grade, note: draft.note)
                } else {
                    _ = try await session.recordDefense(subjectID: subjectID, workID: workID, studentID: studentID, questions: inputs, grade: draft.grade, note: draft.note)
                }
                actionError = nil
                onSaved()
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
            if let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
        }
    }
}
