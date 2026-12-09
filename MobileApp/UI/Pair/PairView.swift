import SwiftUI

/// The pair in progress: the Defenses recorded since it started, and the way to record more.
struct PairView: View {
    let model: AppModel
    let session: TeacherSession
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var editor: EditorRequest?
    @State private var deleting: DefenseRecord?
    @State private var isConfirmingEnd = false
    @State private var isSyncing = false
    @State private var actionError: (any Error)?

    /// What the editor sheet opens on. The Subject and Work are resolved here, when it opens: the pair may end while
    /// the editor is open, and the editor keeps its draft, its Student search and its question bank.
    private struct EditorRequest: Identifiable {
        let id = UUID()
        let mode: DefenseEditorMode
        let subjectID: UUID?
        let workID: UUID?

        @MainActor
        init(mode: DefenseEditorMode, session: TeacherSession) {
            self.mode = mode
            switch mode {
            case .new:
                subjectID = session.pair?.subjectID
                workID = session.pair?.workID
            case .edit(let record):
                workID = record.workID
                subjectID = session.subjects.first { subject in
                    session.works(subjectID: subject.id).contains { $0.id == record.workID }
                }?.id
            }
        }
    }

    var body: some View {
        ZStack {
            if let pair = session.pair {
                content(for: pair)
            }
        }
        // On the outer view, which stays when the pair ends: a sheet on the pair's content would be dismissed with it.
        .sheet(item: $editor, onDismiss: popIfPairEnded) { request in
            DefenseEditor(model: model, session: session, mode: request.mode, subjectID: request.subjectID, workID: request.workID)
        }
        // The pair ends here, or when a sync finds its Work gone from the spreadsheet. While an editor is open it keeps
        // its draft on screen; the screen pops when the editor closes.
        .onChange(of: session.pair == nil) { _, isGone in
            if isGone, editor == nil { popIfPairEnded() }
        }
    }

    private func content(for pair: Pair) -> some View {
        let defenses = session.pairDefenses()
        let workName = session.works(subjectID: pair.subjectID).first { $0.id == pair.workID }?.name ?? ""
        return List {
            if let error = actionError ?? session.syncError(subjectID: pair.subjectID) {
                Section {
                    ErrorBanner(message: UserMessage.for(error), isSigningIn: model.account.isBusy, perform: perform)
                }
            }
            Section {
                ForEach(defenses) { defense in
                    row(for: defense)
                        .accessibilityIdentifier("defenseRow")
                        // No destructive role: a full swipe would animate the row away before the confirmation.
                        .swipeActions {
                            Button("Delete") { deleting = defense }
                                .tint(.red)
                        }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subtitle(of: pair))
                    if let pending = pendingText(count: session.pendingChangeCount(subjectID: pair.subjectID)) {
                        Text(pending)
                    }
                }
                .textCase(nil)
                .font(.subheadline)
            }
        }
        .overlay {
            if defenses.isEmpty {
                ContentUnavailableView("Record the first Defense", systemImage: "checkmark.seal")
            }
        }
        .navigationTitle(workName)
        .navigationBarTitleDisplayMode(.large)
        .toolbar { toolbar(for: pair) }
        .safeAreaInset(edge: .bottom) {
            FloatingControls {
                Button { editor = EditorRequest(mode: .new(focusSearch: true), session: session) } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .floatingBar()
                .accessibilityLabel("Find Student")
                Button { editor = EditorRequest(mode: .new(focusSearch: false), session: session) } label: {
                    Label("New Defense", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
                .accessibilityIdentifier("newDefense")
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .confirmationDialog("Delete this Defense?", isPresented: isConfirmingDelete, titleVisibility: .visible, presenting: deleting) { defense in
            Button("Delete", role: .destructive) { delete(defense) }
        } message: { defense in
            if defense.isStudentListed {
                Text("The Defense of \(defense.studentName) is removed from the Journal.")
            } else {
                Text("This Defense is removed from the Journal.")
            }
        }
        .confirmationDialog("End this pair?", isPresented: $isConfirmingEnd, titleVisibility: .visible) {
            Button("End Pair", role: .destructive) { endPair() }
        } message: {
            Text("The recorded Defenses stay in the Journal.")
        }
    }

    /// A Defense opens in the editor; one whose Student a pull removed cannot be opened, only deleted.
    @ViewBuilder
    private func row(for defense: DefenseRecord) -> some View {
        let row = DefenseRow(defense: defense, timeZone: session.timeZone)
        if defense.isStudentListed {
            Button { editor = EditorRequest(mode: .edit(defense), session: session) } label: { row }
                .buttonStyle(.plain)
        } else {
            row
        }
    }

    private func popIfPairEnded() {
        if session.pair == nil, router.path.last == .pair { router.path.removeLast() }
    }

    @ToolbarContentBuilder
    private func toolbar(for pair: Pair) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: sync) {
                if isSyncing {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
            }
            .badge(session.pendingChangeCount(subjectID: pair.subjectID))
            .disabled(isSyncing)
            .accessibilityLabel("Sync")
            .accessibilityIdentifier("syncButton")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Open in Google Sheets", systemImage: "tablecells") { openSpreadsheet(of: pair) }
                Button("End Pair", systemImage: "stop.circle", role: .destructive) { isConfirmingEnd = true }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("More")
        }
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private func subtitle(of pair: Pair) -> String {
        let subject = session.subjects.first { $0.id == pair.subjectID }?.name ?? ""
        let subgroup = pair.subgroup ?? String(localized: "All subgroups")
        return [subject, pair.group, subgroup].joined(separator: " · ")
    }

    private func pendingText(count: Int) -> LocalizedStringResource? {
        switch count {
        case 0: nil
        case 1: "1 change waiting to sync"
        default: "\(count) changes waiting to sync"
        }
    }

    private func sync() {
        actionError = nil
        isSyncing = true
        Task {
            try? await session.syncNow()
            isSyncing = false
        }
    }

    private func delete(_ defense: DefenseRecord) {
        actionError = nil
        Task {
            do {
                try await session.deleteDefense(id: defense.id)
            } catch {
                actionError = error
            }
        }
    }

    private func endPair() {
        actionError = nil
        session.endPair()
    }

    private func openSpreadsheet(of pair: Pair) {
        if let url = session.spreadsheetURL(subjectID: pair.subjectID) { openURL(url) }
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
            if let pair = session.pair { openSpreadsheet(of: pair) }
        }
    }
}
