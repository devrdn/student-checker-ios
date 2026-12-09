import SwiftUI

/// Chooses the Group, Subgroup and Work of a new pair and starts it.
struct PairSetupSheet: View {
    let session: TeacherSession
    let subjectID: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var group: String
    @State private var subgroup: String?
    @State private var workID: UUID?
    @State private var isConfirmingReplacement = false
    @State private var startError: (any Error)?

    init(session: TeacherSession, subjectID: UUID) {
        self.session = session
        self.subjectID = subjectID
        _group = State(initialValue: session.groups(subjectID: subjectID).first { !$0.isEmpty } ?? "")
        _workID = State(initialValue: Self.orderedWorks(session.works(subjectID: subjectID)).first?.id)
    }

    var body: some View {
        let groups = session.groups(subjectID: subjectID).filter { !$0.isEmpty }
        let subgroups = session.subgroups(subjectID: subjectID, group: group)
        let works = Self.orderedWorks(session.works(subjectID: subjectID))
        NavigationStack {
            Form {
                if let startError {
                    Section { ErrorBanner(message: UserMessage.for(startError)) { perform($0) } }
                }
                Section {
                    Picker("Group", selection: $group) {
                        ForEach(groups, id: \.self) { Text($0).tag($0) }
                    }
                    Picker("Subgroup", selection: $subgroup) {
                        Text("All").tag(String?.none)
                        ForEach(subgroups, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                    Picker("Work", selection: $workID) {
                        ForEach(works) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                } footer: {
                    if groups.isEmpty {
                        Text("Add Students with a Group to start a pair.")
                    }
                }
            }
            .navigationTitle("Start Pair")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: start) {
                    Text("Start").frame(maxWidth: .infinity)
                }
                .primaryActionStyle()
                .accessibilityIdentifier("pairStart")
                .disabled(groups.isEmpty || workID == nil)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .onChange(of: group) {
                subgroup = nil
                startError = nil
            }
            .onChange(of: subgroup) { startError = nil }
            .onChange(of: workID) { startError = nil }
            .confirmationDialog(replacementTitle, isPresented: $isConfirmingReplacement, titleVisibility: .visible) {
                Button("End Pair and Start New", role: .destructive) { begin() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func perform(_ action: UserMessage.Action) {
        switch action {
        case .openSpreadsheet:
            if let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
        case .signIn:
            break // Starting a pair has no sign-in failure; the Subject screen offers sign-in.
        }
    }

    private func start() {
        startError = nil
        if session.pair != nil {
            isConfirmingReplacement = true
        } else {
            begin()
        }
    }

    private func begin() {
        guard let workID else { return }
        do {
            try session.startPair(subjectID: subjectID, group: group, subgroup: subgroup, workID: workID)
            router.path = [.subject(subjectID), .pair]
            dismiss()
        } catch {
            startError = error
        }
    }

    private var replacementTitle: LocalizedStringResource {
        guard let pair = session.pair,
              let name = session.works(subjectID: pair.subjectID).first(where: { $0.id == pair.workID })?.name else {
            return "End the current pair and start a new one?"
        }
        return "End the pair for \(name) and start a new one?"
    }

    /// Labs in their order, then the Individual Work.
    private static func orderedWorks(_ works: [Work]) -> [Work] {
        works.filter { $0.kind == .lab } + works.filter { $0.kind == .individual }
    }
}
