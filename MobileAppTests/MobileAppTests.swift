import Testing
@testable import MobileApp

struct MobileAppTests {
    @MainActor
    @Test func contentViewBuilds() {
        _ = ContentView().body
    }
}
