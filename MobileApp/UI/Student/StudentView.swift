import SwiftUI

/// One Student: their Group, then a section per Work with every attempt, a "New Defense" button, and More (Open in
/// Google Sheets, Remove Student). A removed Student's screen is read-only: attempts can be read and deleted, not
/// edited or added.
struct StudentView: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    let studentID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var editor: EditorRequest?
    #if DEBUG
    @State private var didOpenDebugEditor = false
    #endif
    @State private var defenseToDelete: DefenseRecord?
    @State private var studentToRemove: Student?
    @State private var actionError: (any Error)?
    /// The screen is closing after Remove Student: the removal must not close it a second time (which could pop the
    /// roster too) when the Student had no Defenses and so leaves nothing to show.
    @State private var isLeaving = false

    var body: some View {
        let student = session.students(subjectID: subjectID).first { $0.id == studentID }
        let saved = student ?? session.removedStudents(subjectID: subjectID).first { $0.id == studentID }
        let sections = Self.visibleSections(session.studentDefenses(subjectID: subjectID, studentID: studentID),
                                            isStudentListed: student != nil)
        let isConnected = session.subjects.first { $0.id == subjectID }?.connection != nil
        let block = student == nil ? nil : Self.removalBlock(
            isConnected: isConnected,
            hasPendingChanges: session.pendingStudentIDs(subjectID: subjectID).contains(studentID),
            hasDefenses: sections.contains { !$0.defenses.isEmpty }
        )
        List {
            if let actionError {
                Section {
                    ErrorBanner(message: UserMessage.for(actionError), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            if sections.isEmpty {
                // A listed Student in a Subject with no Works: name the missing step.
                Section {
                    ContentUnavailableView {
                        Label("Add a Lab first", systemImage: "list.bullet.clipboard")
                    } description: {
                        Text("Each Lab gets a section here, with a New Defense button.")
                    }
                    .listRowBackground(Color.clear)
                } header: {
                    if let groups = Self.groupLine(of: saved) {
                        Text(groups)
                            .font(.subheadline)
                            .textCase(nil)
                    }
                }
            }
            ForEach(sections) { section in
                workSection(section, isStudentListed: student != nil,
                            groups: section.id == sections.first?.id ? Self.groupLine(of: saved) : nil)
            }
            if let block {
                Section {} footer: {
                    Text(block)
                }
            }
        }
        .navigationTitle(Self.title(of: saved))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Without a spreadsheet link "Open in Google Sheets" would do nothing: it is left out, and so is the menu
            // when nothing else is in it (a removed Student).
            let hasSpreadsheet = session.spreadsheetURL(subjectID: subjectID) != nil
            if hasSpreadsheet || student != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if hasSpreadsheet {
                            Button("Open in Google Sheets", systemImage: "tablecells", action: openSpreadsheet)
                        }
                        if let student {
                            Section {
                                Button("Remove Student", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
                                    studentToRemove = student
                                }
                                .disabled(block != nil)
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("moreMenu")
                    // On the More button, so the dialog points at where Remove Student was chosen.
                    .removeStudentConfirmation(of: $studentToRemove, session: session, subjectID: subjectID,
                                               onFailure: { actionError = $0 }, onRemoved: {
                                                   isLeaving = true
                                                   dismiss()
                                               })
                }
            }
        }
        // The last Defense of a removed Student is gone, and the phone forgets them with it: nothing left to show.
        .onChange(of: student == nil && sections.isEmpty) { _, isGone in
            if isGone, !isLeaving { dismiss() }
        }
        .sheet(item: $editor) { request in
            DefenseEditor(model: model, session: session, subjectID: subjectID, mode: request.mode, opensQuestionBank: request.opensQuestionBank)
        }
        #if DEBUG
        // `-UITestOpen editor` / `bank`: a new Defense on Lab 2, once.
        .task {
            guard !didOpenDebugEditor, let screen = model.debugScreen, screen == .editor || screen == .bank,
                  let work = session.works(subjectID: subjectID).first(where: { $0.name == "Lab 2" }) else { return }
            didOpenDebugEditor = true
            editor = EditorRequest(mode: .new(studentID: studentID, workID: work.id), opensQuestionBank: screen == .bank)
        }
        #endif
    }

    // MARK: Sections

    @ViewBuilder
    private func workSection(_ section: WorkDefenses, isStudentListed: Bool, groups: String?) -> some View {
        Section {
            if section.defenses.isEmpty {
                Text("Not defended yet")
                    .foregroundStyle(.secondary)
            }
            ForEach(section.defenses) { record in
                if let work = section.work {
                    Button { editor = EditorRequest(mode: .edit(record)) } label: {
                        AttemptRow(record: record, timeZone: session.timeZone)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        // Not `.destructive`: the swipe only asks; the dialog confirms.
                        Button("Delete") { defenseToDelete = record }
                            .tint(.red)
                    }
                    .contextMenu {
                        Button("Open", systemImage: "square.and.pencil") { editor = EditorRequest(mode: .edit(record)) }
                        Button("Delete Defense", systemImage: "trash", role: .destructive) { defenseToDelete = record }
                    }
                    // On the row, so the dialog points at the attempt it names.
                    .confirmationDialog(Text(verbatim: AttemptRow.deleteTitle(attempt: record.attempt, workName: work.name)),
                                        isPresented: Binding(get: { defenseToDelete?.id == record.id },
                                                             set: { if !$0 { defenseToDelete = nil } }),
                                        titleVisibility: .visible) {
                        Button("Delete Defense", role: .destructive) { delete(record) }
                    } message: {
                        Text("It is removed from the Journal.")
                    }
                } else {
                    AttemptRow(record: record, timeZone: session.timeZone)
                }
            }
            if let work = section.work, isStudentListed {
                Button {
                    editor = EditorRequest(mode: .new(studentID: studentID, workID: work.id))
                } label: {
                    // Wraps at the space, never mid-word, at the largest sizes.
                    Label("New Defense", systemImage: "plus")
                }
                .frame(minHeight: 44, alignment: .leading)
            }
        } header: {
            VStack(alignment: .leading, spacing: 8) {
                // The Group line sits above the first Work, as the screen's own first header.
                if let groups {
                    Text(groups)
                        .font(.subheadline)
                        .textCase(nil)
                }
                if let work = section.work {
                    Text(work.name)
                } else {
                    Text("Removed Work")
                }
            }
        }
    }

    // MARK: Helpers

    /// A removed Student's screen only reads and deletes what they did: Works without a Defense of theirs are left out.
    static func visibleSections(_ sections: [WorkDefenses], isStudentListed: Bool) -> [WorkDefenses] {
        isStudentListed ? sections : sections.filter { !$0.defenses.isEmpty }
    }

    static func title(of student: Student?) -> String {
        if let name = student?.fullName, !name.isEmpty { return name }
        return String(localized: "Removed Student")
    }

    /// "21-1 · 21-1/1"; nil when the phone knows no Group.
    static func groupLine(of student: Student?) -> String? {
        guard let student else { return nil }
        let parts = [student.group, student.subgroup ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Why Remove Student is disabled; nil when it can be done. A Student added offline who has no Defenses yet reads
    /// as the Student, not as Defenses to sync.
    static func removalBlock(isConnected: Bool, hasPendingChanges: Bool, hasDefenses: Bool = true) -> LocalizedStringResource? {
        if !isConnected { return "Connect a spreadsheet first" }
        if hasPendingChanges { return hasDefenses ? "Sync this Student's Defenses first" : "Sync this Student first" }
        return nil
    }

    // MARK: Actions

    private func delete(_ record: DefenseRecord) {
        actionError = nil
        Task {
            do {
                try await session.deleteDefense(id: record.id)
            } catch {
                actionError = error
            }
        }
    }

    private func openSpreadsheet() {
        if let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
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
            openSpreadsheet()
        }
    }
}

extension View {
    /// "Remove <name>?" for the Student set in `student`; removing returns before the spreadsheet is written.
    /// Attached to the row (or button) that asked, with that row's Student as `rowStudentID`, so the dialog points at it.
    func removeStudentConfirmation(of student: Binding<Student?>, for rowStudentID: UUID? = nil, session: TeacherSession, subjectID: UUID,
                                   onFailure: @escaping ((any Error)) -> Void, onRemoved: @escaping () -> Void) -> some View {
        confirmationDialog(
            Text("Remove \(student.wrappedValue?.fullName ?? "")?"),
            isPresented: Binding(get: { student.wrappedValue.map { rowStudentID == nil || $0.id == rowStudentID } ?? false },
                                 set: { if !$0 { student.wrappedValue = nil } }),
            titleVisibility: .visible, presenting: student.wrappedValue
        ) { student in
            Button("Remove Student", role: .destructive) {
                Task {
                    do {
                        try await session.removeStudent(subjectID: subjectID, studentID: student.id)
                        onRemoved()
                    } catch {
                        onFailure(error)
                    }
                }
            }
        } message: { _ in
            Text("They leave the Students sheet and their Group sheet. Their Defenses stay in the Journal.")
        }
    }
}
