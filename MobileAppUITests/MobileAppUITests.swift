import XCTest

final class MobileAppUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCheckScreenIsShown() throws {
        let app = XCUIApplication()
        app.launch()

        let title = app.navigationBars.staticTexts["Google Sheets Check"]
        XCTAssertTrue(title.waitForExistence(timeout: 5) || app.staticTexts["sheetCheckTitle"].waitForExistence(timeout: 1))
    }
}
