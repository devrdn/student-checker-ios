import XCTest

final class MobileAppUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testGreetingIsShown() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["greeting"].waitForExistence(timeout: 5))
    }
}
