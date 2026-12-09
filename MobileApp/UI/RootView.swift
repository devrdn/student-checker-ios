import SwiftUI

/// The app's one navigation stack, rooted at the Subjects list.
struct RootView: View {
    let model: AppModel
    @State private var router = AppRouter()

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
        #if DEBUG
        .onChange(of: model.debugScreen) { _, screen in
            if let screen, let session = model.session { router.path = UITestSeed.path(for: screen, session: session) }
        }
        #endif
    }

    @ViewBuilder
    private func destination(for route: Route) -> some View {
        if let session = model.session {
            switch route {
            case .subject(let id):
                SubjectView(model: model, session: session, subjectID: id)
            case .student:
                // The Student screen is not built yet (Plan 5, Task 10); the roster's names already lead here.
                EmptyView()
            case .students(let id):
                StudentsView(session: session, subjectID: id)
            case .works(let id):
                WorksView(session: session, subjectID: id)
            case .questions(let subjectID, let workID):
                PreparedQuestionsView(model: model, session: session, subjectID: subjectID, workID: workID)
            }
        }
    }
}
