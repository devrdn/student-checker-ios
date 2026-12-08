import SwiftUI

/// The app's one navigation stack, rooted at the Subjects list. At launch with a pair in progress it opens on the
/// pair, with the pair's Subject one step back.
struct RootView: View {
    let model: AppModel
    @State private var router: AppRouter

    init(model: AppModel) {
        self.model = model
        let session = model.session
        _router = State(initialValue: AppRouter(path: AppRouter.launchPath(pair: session?.pair, subjects: session?.subjects ?? [])))
    }

    var body: some View {
        NavigationStack(path: $router.path) {
            Group {
                if let session = model.session {
                    SubjectsView(model: model, session: session)
                } else {
                    ContentUnavailableView {
                        Label("Your data can't be opened", systemImage: "exclamationmark.triangle")
                    } description: {
                        if let startupError = model.startupError {
                            Text(startupError)
                        }
                    }
                }
            }
            .navigationDestination(for: Route.self) { route in
                destination(for: route)
            }
        }
        .environment(router)
    }

    @ViewBuilder
    private func destination(for route: Route) -> some View {
        switch route {
        case .subject(let id):
            if let session = model.session {
                SubjectView(model: model, session: session, subjectID: id)
            }
        case .students(let id):
            if let session = model.session {
                StudentsView(session: session, subjectID: id)
            }
        case .works(let id):
            if let session = model.session {
                WorksView(session: session, subjectID: id)
            }
        case .questions(let subjectID, let workID):
            if let session = model.session {
                PreparedQuestionsView(model: model, session: session, subjectID: subjectID, workID: workID)
            }
        case .pair:
            RoutePlaceholder(route: route)
        }
    }
}

/// Stands in for the pair screen Task 6 adds.
private struct RoutePlaceholder: View {
    let route: Route

    var body: some View {
        switch route {
        case .pair: Text("Pair").navigationTitle("Pair")
        default: EmptyView()
        }
    }
}
