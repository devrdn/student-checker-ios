import SwiftUI

/// One Subject. Connected, it is the Group roster: the chosen Group's Students, each with a chip per Work that starts
/// a new Defense of that Student on that Work. Not connected, it offers to connect a spreadsheet.
struct SubjectView: View {
    let model: AppModel
    let session: TeacherSession
    let subjectID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppRouter.self) private var router
    @State private var isConnecting = false
    @State private var actionError: (any Error)?
    @State private var isConnectingToExisting = false
    @State private var isConfirmingDisconnect = false
    @State private var isConfirmingRemoval = false
    @State private var isSyncing = false
    @State private var query = ""
    @State private var isSearching = false
    @FocusState private var isSearchFocused: Bool
    /// The Group the roster shows: the remembered one, or the one the teacher picked here; ignored once no Student is
    /// in it.
    @State private var chosenGroup: GroupChoice?
    @State private var editor: EditorRequest?
    @State private var isAddingStudent = false
    @State private var isImporting = false
    @State private var isAddingWork = false
    @State private var studentToRemove: Student?
    /// The widest Work name (or chip value) at the current text size, measured off screen.
    @State private var widestChipContent: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var chipMinimum: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var chipMaximum: CGFloat = 120

    init(model: AppModel, session: TeacherSession, subjectID: UUID) {
        self.model = model
        self.session = session
        self.subjectID = subjectID
        _chosenGroup = State(initialValue: RosterGroupMemory().choice(subjectID: subjectID, among: session.groupChoices(subjectID: subjectID)))
    }

    var body: some View {
        Group {
            if let subject = session.subjects.first(where: { $0.id == subjectID }) {
                content(for: subject)
                    .navigationTitle(subject.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { toolbar(isConnected: subject.connection != nil) }
                    .confirmationDialog("Disconnect from the spreadsheet?", isPresented: $isConfirmingDisconnect, titleVisibility: .visible) {
                        Button("Disconnect", role: .destructive) { disconnect() }
                    } message: {
                        Text("The spreadsheet stays as it is. This iPhone stops syncing with it.")
                    }
                    .confirmationDialog("Remove “\(subject.name)” from this iPhone?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) { remove() }
                    } message: {
                        removalMessage()
                    }
            }
        }
        .sheet(item: $editor) { request in
            // The next Defense is usually another Student's: a search that found this one is done.
            DefenseEditor(model: model, session: session, subjectID: subjectID, mode: request.mode, onSaved: endSearch)
        }
        .sheet(isPresented: $isConnectingToExisting) {
            ConnectExistingSheet { id in
                isConnecting = true
                defer { isConnecting = false }
                actionError = nil
                try await session.connectToExistingSpreadsheet(subjectID: subjectID, spreadsheetID: id)
            }
        }
        .sheet(isPresented: $isAddingStudent) {
            AddStudentSheet(session: session, subjectID: subjectID)
        }
        .sheet(isPresented: $isImporting) {
            ImportStudentsSheet(session: session, subjectID: subjectID)
        }
        .sheet(isPresented: $isAddingWork) {
            AddWorkSheet(session: session, subjectID: subjectID)
        }
    }

    @ViewBuilder
    private func content(for subject: Subject) -> some View {
        if subject.connection != nil {
            roster
        } else {
            connectList
        }
    }

    // MARK: Roster

    private var roster: some View {
        let choices = session.groupChoices(subjectID: subjectID)
        let choice = currentGroup(among: choices)
        let rows = session.roster(subjectID: subjectID, choice: choice, query: query)
        let hasStudents = !session.students(subjectID: subjectID).isEmpty
        let works = session.works(subjectID: subjectID)
        let hasWorks = !works.isEmpty
        let chipWidth = WorkChip.sharedWidth(widestContent: widestChipContent, padding: WorkChip.horizontalPadding,
                                             minimum: chipMinimum, maximum: chipMaximum)
        return List {
            if let banner = bannerError {
                Section {
                    ErrorBanner(message: UserMessage.for(banner), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            if hasStudents && hasWorks {
                Section {
                    ForEach(rows) { row in
                        RosterRowView(
                            row: row,
                            // The search keyboard must not stay up over the next screen.
                            openStudent: {
                                isSearchFocused = false
                                router.path.append(.student(subjectID: subjectID, studentID: row.student.id))
                            },
                            openWork: {
                                isSearchFocused = false
                                editor = EditorRequest(mode: .new(studentID: row.student.id, workID: $0.id))
                            },
                            removeStudent: { studentToRemove = row.student },
                            chipWidth: chipWidth
                        )
                        // On the row, so the dialog points at the Student it names.
                        .removeStudentConfirmation(of: $studentToRemove, for: row.student.id, session: session, subjectID: subjectID,
                                                   onFailure: { actionError = $0 }, onRemoved: {})
                    }
                    if rows.isEmpty, !query.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .listRowBackground(Color.clear)
                    }
                } header: {
                    rosterHeader(choices: choices, choice: choice)
                }
            } else {
                // The missing step stands in for the rows, under the same sync line: changes made meanwhile (Students
                // added offline) or a pull that failed must still show.
                Section {
                    missingStep(hasStudents: hasStudents)
                        .listRowBackground(Color.clear)
                } header: {
                    syncStatusLine
                        .textCase(nil)
                }
            }
        }
        .background { chipContentMeasure(works) }
        .searchable(text: $query, isPresented: $isSearching, prompt: Text("Search Students"))
        .searchFocused($isSearchFocused)
        .refreshable {
            actionError = nil
            // The outcome shows as the Subject's sync error.
            try? await session.refreshSubject(subjectID)
        }
        // Read the remembered Group again when a pull changes the Groups: the first pull brings them, a later one may
        // take the chosen one away.
        .onChange(of: choices) {
            if chosenGroup.map(choices.contains) != true {
                chosenGroup = RosterGroupMemory().choice(subjectID: subjectID, among: choices)
            }
        }
    }

    /// Every Work name and the widest value, drawn invisibly in the chip's fonts to find the widest at the current text
    /// size: the width all chips share.
    private func chipContentMeasure(_ works: [Work]) -> some View {
        ZStack {
            ForEach(works) { work in
                Text(work.name).font(WorkChip.nameFont).fixedSize()
            }
            Text(verbatim: WorkChip.widestValue).font(WorkChip.valueFont).fixedSize()
        }
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { widestChipContent = $0 }
    }

    /// The chosen Group while it still has Students; otherwise the first, until `onChange` reads the remembered one.
    private func currentGroup(among choices: [GroupChoice]) -> GroupChoice? {
        if let chosenGroup, choices.contains(chosenGroup) { return chosenGroup }
        return choices.first
    }

    private func groupSelection(_ choice: GroupChoice?) -> Binding<GroupChoice?> {
        Binding(get: { choice }, set: { picked in
            guard let picked else { return }
            chosenGroup = picked
            RosterGroupMemory().remember(picked, subjectID: subjectID)
        })
    }

    /// The Group menu and the quiet sync line, above the rows.
    private func rosterHeader(choices: [GroupChoice], choice: GroupChoice?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let choice {
                Menu {
                    Picker("Group", selection: groupSelection(choice)) {
                        ForEach(choices, id: \.self) { option in
                            Text(option.label).tag(Optional(option))
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(choice.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "chevron.up.chevron.down")
                            .imageScale(.small)
                    }
                    .font(.headline)
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Group")
                .accessibilityValue(Text(verbatim: choice.label))
                .accessibilityIdentifier("groupMenu")
            }
            syncStatusLine
        }
        .textCase(nil)
        .padding(.bottom, 4)
    }

    /// The quiet line: offline, Google busy, sync off, changes waiting, or all synced; always one line high.
    private var syncStatusLine: some View {
        SyncStatusLine(
            error: session.syncError(subjectID: subjectID),
            pending: session.pendingChangeCount(subjectID: subjectID),
            syncsAutomatically: session.syncsAutomatically
        )
    }

    /// What stands in for the rows while the Subject has no Students or no Works. Each button has an explicit style,
    /// so in a list row it takes only its own taps.
    @ViewBuilder
    private func missingStep(hasStudents: Bool) -> some View {
        if !hasStudents {
            ContentUnavailableView {
                Label("Add Students", systemImage: "person.2")
            } description: {
                Text("Add Students one by one or import a list. Each one gets a row here.")
            } actions: {
                Button("Add Student") { isAddingStudent = true }
                    .buttonStyle(.bordered)
                Button("Import List") { isImporting = true }
                    .buttonStyle(.borderless)
            }
        } else {
            ContentUnavailableView {
                Label("Add a Lab", systemImage: "list.bullet.clipboard")
            } description: {
                Text("Each Student gets a chip per Lab; tap one to record a Defense.")
            } actions: {
                Button("Add Lab") { isAddingWork = true }
                    .buttonStyle(.bordered)
            }
        }
    }

    /// A failure the teacher must fix, or one of an action on this screen. One that goes away by itself (offline,
    /// Google busy) is the quiet line in the header instead.
    private var bannerError: (any Error)? {
        if let actionError { return actionError }
        guard let error = session.syncError(subjectID: subjectID), SyncStatus.showsBanner(for: error) else { return nil }
        return error
    }

    // MARK: Not connected

    private var connectList: some View {
        List {
            if let actionError {
                Section {
                    ErrorBanner(message: UserMessage.for(actionError), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            Section {
                Button { connect { try await session.connectToNewSpreadsheet(subjectID: subjectID) } } label: {
                    connectLabel("Create New Spreadsheet")
                }
                .disabled(isConnecting)
                Button { isConnectingToExisting = true } label: {
                    connectLabel("Use Existing Spreadsheet…")
                }
                .disabled(isConnecting)
            } header: {
                Text("Spreadsheet")
            } footer: {
                Text("Connect a spreadsheet first. The Subject's Students, Works and Defenses are kept in it.")
            }
        }
    }

    private func connectLabel(_ title: LocalizedStringKey) -> some View {
        HStack {
            Text(title)
            if isConnecting {
                Spacer()
                ProgressView()
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(isConnected: Bool) -> some ToolbarContent {
        if isConnected {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: sync) {
                    if isSyncing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(isSyncing)
                .accessibilityLabel("Sync")
                .accessibilityIdentifier("syncButton")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if isConnected {
                    Section {
                        Button("Students", systemImage: "person.2") { router.path.append(.students(subjectID)) }
                        Button("Works", systemImage: "list.bullet.clipboard") { router.path.append(.works(subjectID)) }
                    }
                    Section {
                        Button("Open in Google Sheets", systemImage: "tablecells", action: openSpreadsheet)
                        Button("Disconnect", systemImage: "link", role: .destructive) { isConfirmingDisconnect = true }
                    }
                }
                Section {
                    Button("Remove from This iPhone", systemImage: "trash", role: .destructive) { isConfirmingRemoval = true }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier("moreMenu")
        }
    }

    // MARK: Actions

    private func removalMessage() -> Text {
        let pending = session.pendingChangeCount(subjectID: subjectID)
        if pending > 0 {
            if pending == 1 {
                return Text("1 change hasn't reached the spreadsheet and will be lost. The spreadsheet itself isn't touched.")
            }
            return Text("\(pending) changes haven't reached the spreadsheet and will be lost. The spreadsheet itself isn't touched.")
        }
        return Text("The spreadsheet itself isn't touched.")
    }

    /// Closes the search and clears its text, so the roster shows the whole Group again.
    private func endSearch() {
        isSearchFocused = false
        isSearching = false
        query = ""
    }

    /// The Sync button: syncs every Subject now; the outcome shows as the Subject's sync line or banner.
    private func sync() {
        actionError = nil
        isSyncing = true
        Task {
            try? await session.syncNow()
            isSyncing = false
        }
    }

    private func connect(_ action: @escaping () async throws -> Void) {
        isConnecting = true
        actionError = nil
        Task {
            do {
                try await action()
            } catch {
                actionError = error
            }
            isConnecting = false
        }
    }

    private func disconnect() {
        actionError = nil
        do {
            try session.disconnect(subjectID: subjectID)
        } catch {
            actionError = error
        }
    }

    private func remove() {
        actionError = nil
        let pending = session.pendingChangeCount(subjectID: subjectID)
        do {
            try session.removeSubject(subjectID: subjectID, discardingPendingChanges: pending > 0)
            dismiss()
        } catch {
            actionError = error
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
