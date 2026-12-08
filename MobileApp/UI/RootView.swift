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
            SubjectsPlaceholder(model: model)
                .navigationDestination(for: Route.self) { route in
                    RoutePlaceholder(route: route)
                }
        }
        .environment(router)
    }
}

/// Stands in for the Subjects screen until Task 4.
private struct SubjectsPlaceholder: View {
    let model: AppModel
    #if DEBUG
    @State private var isShowingSheetCheck = false
    #endif

    var body: some View {
        Group {
            if let session = model.session {
                List(session.subjects) { subject in
                    NavigationLink(subject.name, value: Route.subject(subject.id))
                }
            } else {
                ContentUnavailableView {
                    Label("Your data can't be opened", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(model.startupError ?? "")
                }
            }
        }
        .navigationTitle("Subjects")
        #if DEBUG
        .toolbar {
            Button("Google Sheets Check") { isShowingSheetCheck = true }
        }
        .sheet(isPresented: $isShowingSheetCheck) {
            SheetCheckView(model: model)
        }
        #endif
    }
}

/// Stands in for the screens Tasks 4–6 add.
private struct RoutePlaceholder: View {
    let route: Route

    var body: some View {
        switch route {
        case .subject: Text("Subject").navigationTitle("Subject")
        case .pair: Text("Pair").navigationTitle("Pair")
        case .students: Text("Students").navigationTitle("Students")
        case .works: Text("Works").navigationTitle("Works")
        case .questions: Text("Prepared Questions").navigationTitle("Prepared Questions")
        }
    }
}
