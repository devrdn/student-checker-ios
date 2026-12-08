import SwiftUI

@main
struct MobileAppApp: App {
    @Environment(\.scenePhase) private var scenePhase
    /// Nil while the unit tests are hosted in the app: they must not build the real session.
    @State private var model: AppModel? = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        ? AppModel() : nil

    var body: some Scene {
        WindowGroup {
            if let model {
                SheetCheckView(model: model)
                    .onOpenURL { _ = model.account.handle($0) }
                    .onChange(of: scenePhase, initial: true) { _, phase in
                        Task {
                            switch phase {
                            case .active: await model.sceneBecameActive()
                            case .background: await model.sceneWentToBackground()
                            default: break
                            }
                        }
                    }
            } else {
                EmptyView()
            }
        }
    }
}
