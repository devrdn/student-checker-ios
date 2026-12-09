import XCTest

/// Smoke tests against the in-memory fake gateway. The seed (a Subject "Web development" with two Students and two
/// Labs) is typed into the fake and pulled alongside the first sync, so every test waits for the rows it needs.
final class MobileAppUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(offline: Bool = false, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestFakeGateway"] + (offline ? ["-UITestOffline"] : []) + arguments
        app.launch()
        return app
    }

    @MainActor
    func testLaunchShowsSubjects() throws {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Web development"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testSetUpAPair() throws {
        let app = launch()
        openSubject(in: app)
        startPair(in: app, work: nil)
        XCTAssertTrue(app.navigationBars["Lab 1"].waitForExistence(timeout: 5))

        app.navigationBars["Lab 1"].buttons.firstMatch.tap()
        startPair(in: app, work: "Lab 2", expectsConfirmation: true)
        XCTAssertTrue(app.navigationBars["Lab 2"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testRecordOneDefense() throws {
        let app = launch(offline: true)
        openSubject(in: app)
        startPair(in: app, work: nil)
        XCTAssertTrue(app.navigationBars["Lab 1"].waitForExistence(timeout: 5))

        app.buttons["newDefense"].tap()
        let search = app.textFields["studentSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Ivan")
        let student = app.buttons["Petrov Ivan, 21-1"]
        XCTAssertTrue(student.waitForExistence(timeout: 5))
        student.tap()

        app.buttons["Add Question"].tap()
        let question = app.buttons["What does a PHP session store?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.tap()

        // The new Asked Question starts unmarked; Save needs it marked.
        let answered = app.buttons["Answered"]
        XCTAssertTrue(answered.waitForExistence(timeout: 5))
        answered.tap()
        app.buttons["saveDefense"].tap()

        let rows = app.buttons.matching(identifier: "defenseRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("Petrov Ivan"))
        XCTAssertTrue(app.buttons["saveDefense"].waitForNonExistence(timeout: 5))
        // The pending count reads through the Pair header line: the toolbar badge is not exposed to XCUITest.
        let pending = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ changes? waiting to sync")).firstMatch
        XCTAssertTrue(pending.waitForExistence(timeout: 5))
    }

    @MainActor
    func testRemovedStudentDefenseStaysAndIsNotOpenable() throws {
        let app = launch(arguments: ["-UITestPairWithDefenses", "-UITestRemovedStudentDefense"])
        let removed = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Removed Student")).firstMatch
        let row = removed.exists ? removed : app.staticTexts["Removed Student"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        // It is not tappable: no editor opens.
        XCTAssertFalse(app.buttons["saveDefense"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testPairEndingKeepsTheOpenEditor() throws {
        let app = launch(arguments: ["-UITestPairWithDefenses", "-UITestEndPairLater"])
        let new = app.buttons["newDefense"]
        XCTAssertTrue(new.waitForExistence(timeout: 20))
        new.tap()
        XCTAssertTrue(app.buttons["saveDefense"].waitForExistence(timeout: 5))
        // The seed ends the pair twelve seconds in; the editor stays with its draft and says why.
        let message = app.staticTexts["This pair has ended because its Work is no longer in the spreadsheet."]
        XCTAssertTrue(message.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["saveDefense"].exists)
        // The editor keeps its Work: the question bank is still reachable.
        XCTAssertTrue(app.buttons["Add Question"].exists)
    }

    // MARK: Steps

    @MainActor
    private func openSubject(in app: XCUIApplication) {
        let subject = app.buttons.matching(identifier: "subjectRow").firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        subject.tap()
    }

    /// Opens Start Pair on the Subject screen, picks the Work (the sheet opens on Group 21-1 and Lab 1) and starts.
    @MainActor
    private func startPair(in app: XCUIApplication, work: String?, expectsConfirmation: Bool = false) {
        // The Subject's Works arrive with the first sync, which enables Start Pair.
        let start = app.buttons["startPair"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        let enabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: start)
        wait(for: [enabled], timeout: 10)
        start.tap()
        let confirmStart = app.buttons["pairStart"]
        XCTAssertTrue(confirmStart.waitForExistence(timeout: 5))
        if let work {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Work,")).firstMatch.tap()
            let option = app.buttons[work]
            XCTAssertTrue(option.waitForExistence(timeout: 5))
            option.tap()
        }
        confirmStart.tap()
        if expectsConfirmation {
            let confirm = app.buttons["End Pair and Start New"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
        }
    }
}
