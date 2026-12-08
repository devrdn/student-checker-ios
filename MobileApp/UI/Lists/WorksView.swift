import SwiftUI

/// The Subject's Works: the Labs in sheet order, then the Individual Work. Tapping one opens its prepared questions.
struct WorksView: View {
    let session: TeacherSession
    let subjectID: UUID
    @State private var isAddingWork = false

    var body: some View {
        let works = session.works(subjectID: subjectID)
        let labs = works.filter { $0.kind == .lab }
        let individual = works.filter { $0.kind == .individual }
        List {
            if !labs.isEmpty {
                Section("Labs") {
                    ForEach(labs) { row(for: $0) }
                }
            }
            if !individual.isEmpty {
                Section("Individual Work") {
                    ForEach(individual) { row(for: $0) }
                }
            }
        }
        .overlay {
            if works.isEmpty {
                ContentUnavailableView("No Works", systemImage: "list.bullet.clipboard", description: Text("Add a Lab to start recording defenses."))
            }
        }
        .navigationTitle("Works")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { isAddingWork = true } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Work")
            }
        }
        .sheet(isPresented: $isAddingWork) {
            AddWorkSheet(session: session, subjectID: subjectID)
        }
    }

    private func row(for work: Work) -> some View {
        let count = session.preparedQuestions(subjectID: subjectID, workID: work.id).count
        return NavigationLink(value: Route.questions(subjectID: subjectID, workID: work.id)) {
            LabeledContent {
                Text(count == 1 ? "1 question" : "\(count) questions")
            } label: {
                Text(work.name)
            }
        }
    }
}
