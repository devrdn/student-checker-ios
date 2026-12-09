#if DEBUG
import SwiftUI

/// A temporary screen for checking the real Google integration by hand (docs/manual-checks/google-sheets.md).
/// Debug builds only, opened from the account menu.
struct SheetCheckView: View {
    let model: AppModel
    @State private var isBusy = false
    @State private var actionError: String?

    private var account: GoogleAccount { model.account }
    private var session: TeacherSession? { model.session }
    private var subject: Subject? {
        session?.subjects.last { $0.name.hasPrefix("Sheet Check ") }
    }

    var body: some View {
        NavigationStack {
            Form {
                accountSection
                checkSection
                statusSection
            }
            .navigationTitle("Google Sheets Check")
            .accessibilityIdentifier("sheetCheckTitle")
            .overlay {
                if isBusy {
                    ProgressView("Working…").padding().background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
        }
    }

    private var accountSection: some View {
        Section("Account") {
            switch account.state {
            case .notConfigured:
                Text("Google sign-in is not configured")
                Text("See docs/setup/google-cloud.md").font(.footnote).foregroundStyle(.secondary)
            case .signedOut:
                Button("Sign In with Google") { run { try await account.signIn() } }.disabled(isBusy)
            case .signedIn(let email):
                Text("Signed in as \(email)")
                Button("Sign Out", role: .destructive) { account.signOut() }.disabled(isBusy)
            }
        }
    }

    private var checkSection: some View {
        Section("Check") {
            Button("Run Check") { run(runCheck) }
            Button("Add Student") { run(addStudent) }.disabled(subject == nil)
            Button("Add Lab") { run(addLab) }.disabled(subject == nil)
            Button("Record Defense for Ivanova") { run(recordRetake) }.disabled(subject == nil)
            Button("Sync Now") { run { try await session?.syncNow() } }
        }
        .disabled(isBusy || session == nil)
    }

    private var statusSection: some View {
        Section("Status") {
            if let startupError = model.startupError {
                Text(startupError).foregroundStyle(.red)
            }
            if let subject, let session {
                Text(subject.name)
                Text("Pending changes: \((try? session.subjectState(subject.id).outbox.count) ?? 0)")
                if let url = session.spreadsheetURL(subjectID: subject.id) {
                    Link("Open Spreadsheet", destination: url)
                }
            }
            if let error = actionError ?? session?.lastSyncError.map({ "\($0)" }) {
                Text(error).foregroundStyle(.red)
            }
        }
    }

    // MARK: Actions

    private func run(_ action: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        actionError = nil
        Task {
            do {
                try await action()
            } catch {
                actionError = "\(error)"
            }
            isBusy = false
        }
    }

    private func runCheck() async throws {
        guard let session else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm"
        let subject = try session.createSubject(name: "Sheet Check \(formatter.string(from: .now))")
        try await session.connectToNewSpreadsheet(subjectID: subject.id)
        let ivanova = try await session.addStudent(subjectID: subject.id, fullName: "Ivanova Anna", group: "21-1", subgroup: "1/3")
        let petrov = try await session.addStudent(subjectID: subject.id, fullName: "Petrov Ivan", group: "21-1", subgroup: nil)
        let lab1 = try await session.addWork(subjectID: subject.id, name: "Lab 1", kind: .lab)
        _ = try await session.addWork(subjectID: subject.id, name: "Lab 2", kind: .lab)
        _ = try await session.addWork(subjectID: subject.id, name: "Course Project", kind: .individual)
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: ivanova.id, questions: [
            AskedQuestionInput(source: .typed("What is a B-tree?"), result: .answered),
            AskedQuestionInput(source: .typed("Explain hashing"), result: .half),
        ], grade: nil, note: "Good\nNeeds practice")
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: petrov.id, questions: [], grade: 8, note: "")
        try await session.syncNow()
    }

    private func addStudent() async throws {
        guard let session, let subject else { return }
        _ = try await session.addStudent(subjectID: subject.id, fullName: "Aaronson Bob", group: "21-1", subgroup: nil)
    }

    private func addLab() async throws {
        guard let session, let subject else { return }
        let labs = try session.subjectState(subject.id).works.filter { $0.kind == .lab }.count
        _ = try await session.addWork(subjectID: subject.id, name: "Lab \(labs + 1)", kind: .lab)
    }

    private func recordRetake() async throws {
        guard let session, let subject else { return }
        let state = try session.subjectState(subject.id)
        guard let ivanova = state.students.first(where: { $0.fullName == "Ivanova Anna" }),
              let lab1 = state.works.first(where: { $0.name == "Lab 1" }) else { return }
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: ivanova.id, questions: [], grade: 6, note: "")
    }
}
#endif
