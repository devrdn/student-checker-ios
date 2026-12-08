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
        default:
            RoutePlaceholder(route: route)
        }
    }
}

/// Stands in for the screens Tasks 5 and 6 add.
private struct RoutePlaceholder: View {
    let route: Route

    var body: some View {
        switch route {
        case .subject: EmptyView()
        case .pair: Text("Pair").navigationTitle("Pair")
        case .students: Text("Students").navigationTitle("Students")
        case .works: Text("Works").navigationTitle("Works")
        case .questions: Text("Prepared Questions").navigationTitle("Prepared Questions")
        }
    }
}
