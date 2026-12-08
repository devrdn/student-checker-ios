import SwiftUI

/// The root screen: the teacher's Subjects.
struct SubjectsView: View {
    let model: AppModel
    let session: TeacherSession
    @State private var isAddingSubject = false

    var body: some View {
        Group {
            if session.subjects.isEmpty {
                ContentUnavailableView {
                    Label("Add your first Subject", systemImage: "books.vertical")
                } description: {
                    Text("A Subject is a course you teach, such as Web development.")
                } actions: {
                    Button("Add Subject") { isAddingSubject = true }
                        .buttonStyle(.bordered)
                }
            } else {
                List(session.subjects) { subject in
                    NavigationLink(value: Route.subject(subject.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(subject.name)
                            if let status = status(of: subject) {
                                Text(status)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("subjectRow")
                }
            }
        }
        .navigationTitle("Subjects")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                AccountMenu(model: model)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAddingSubject = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Subject")
            }
        }
        .sheet(isPresented: $isAddingSubject) {
            AddSubjectSheet(session: session)
        }
    }

    private func status(of subject: Subject) -> LocalizedStringResource? {
        guard subject.connection != nil else { return "Not connected" }
        switch session.pendingChangeCount(subjectID: subject.id) {
        case 0: return nil
        case 1: return "1 change not synced"
        case let count: return "\(count) changes not synced"
        }
    }
}
