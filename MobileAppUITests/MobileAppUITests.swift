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
    func testRecordOneDefenseFromTheRoster() throws {
        let app = launch(offline: true)
        openSubject(in: app)

        let chip = rosterRow("Petrov Ivan", in: app).buttons["Lab 2, not defended"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10))
        chip.tap()
        XCTAssertTrue(app.navigationBars["Lab 2"].waitForExistence(timeout: 5))

        app.buttons["Add Question"].tap()
        let question = app.buttons["What does a PHP session store?"]
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.tap()
        app.buttons["Done"].tap()

        // The new Asked Question starts unmarked; Save needs it marked.
        let answered = app.buttons["Answered"]
        XCTAssertTrue(answered.waitForExistence(timeout: 5))
        answered.tap()
        app.buttons["saveDefense"].tap()
        XCTAssertTrue(app.buttons["saveDefense"].waitForNonExistence(timeout: 5))

        let recorded = rosterRow("Petrov Ivan", in: app).buttons["Lab 2, 1 of 1 answered, attempt 1"]
        XCTAssertTrue(recorded.waitForExistence(timeout: 5))
        let offline = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "Offline · [0-9]+ changes? saved on iPhone")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
    }

    /// A Student added offline to a Subject without Labs: "Add a Lab" stands in for the roster, and the quiet sync line
    /// still says the change waits on the iPhone.
    @MainActor
    func testEmptyRosterStillShowsChangesSavedOffline() throws {
        let app = launch(offline: true, arguments: ["-UITestOpen", "emptySubject"])
        let addStudent = app.buttons["Add Student"]
        XCTAssertTrue(addStudent.waitForExistence(timeout: 20))
        addStudent.tap()

        let name = app.textFields["Full Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Shevchenko Taras")
        let group = app.textFields["Group"]
        group.tap()
        group.typeText("21-1")
        app.buttons["Add"].tap()

        XCTAssertTrue(app.staticTexts["Add a Lab"].waitForExistence(timeout: 5))
        let offline = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "Offline · [0-9]+ changes? saved on iPhone")).firstMatch
        XCTAssertTrue(offline.waitForExistence(timeout: 10))
    }

    /// Review Focus 1: at the largest text size every chip wraps onto the screen and stays tappable; nothing scrolls
    /// sideways.
    @MainActor
    func testRosterAtTheLargestTextSize() throws {
        let app = launch(arguments: [
            "-UITestDefenses", "-UITestOpen", "roster",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let window = app.windows.firstMatch
        for name in ["Ivanova Anna", "Petrov Ivan"] {
            let row = rosterRow(name, in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 20), name)
            let chips = row.buttons.matching(identifier: "chip")
            // One chip per Work: Lab 1 and Lab 2.
            XCTAssertEqual(chips.count, 2, name)
            for index in 0..<chips.count {
                let chip = chips.element(boundBy: index)
                scrollUntilHittable(chip, in: app)
                XCTAssertTrue(chip.isHittable, "\(name): \(chip.label)")
                XCTAssertLessThanOrEqual(chip.frame.maxX, window.frame.maxX, "\(name): \(chip.label)")
                XCTAssertGreaterThanOrEqual(chip.frame.minX, window.frame.minX, "\(name): \(chip.label)")
            }
        }
    }

    @MainActor
    func testStudentScreenListsEveryAttempt() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "student"])
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 1")).firstMatch
        let second = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 2")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        XCTAssertTrue(second.exists)
        second.tap()
        let grade = app.buttons["Grade 6"]
        XCTAssertTrue(grade.waitForExistence(timeout: 5))
        XCTAssertTrue(grade.isSelected)
    }

    @MainActor
    func testRemoveAStudentFromTheirScreen() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "student"])
        let more = app.buttons["moreMenu"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        app.buttons["Remove Student"].tap()
        let confirm = app.buttons["Remove Student"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "groupMenu").firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(rosterRow("Ivanova Anna", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Petrov Ivan"].exists)
        XCTAssertFalse(rosterRow("Petrov Ivan", in: app).exists)
    }

    @MainActor
    func testRemovedStudentIsListedAndReadOnly() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestRemovedStudent", "-UITestOpen", "students"])
        let header = app.staticTexts["Removed from the spreadsheet"]
        XCTAssertTrue(header.waitForExistence(timeout: 20))
        let student = app.buttons["Petrov Ivan"]
        for _ in 0..<4 where !student.exists { app.swipeUp() }
        XCTAssertTrue(student.waitForExistence(timeout: 5))
        student.tap()
        let attempt = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 1")).firstMatch
        XCTAssertTrue(attempt.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["New Defense"].exists)
        // Lab 2 has no Defense of his: no empty section for it.
        XCTAssertFalse(app.staticTexts["Not defended yet"].exists)
        XCTAssertFalse(app.staticTexts["Lab 2"].exists)
        attempt.tap()
        XCTAssertTrue(app.staticTexts["This Student is no longer in the spreadsheet."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["saveDefense"].exists)
        XCTAssertFalse(app.buttons["Add Question"].exists)
        // The questions are there to read, with nothing to remove.
        XCTAssertTrue(app.staticTexts["What does a PHP session store?"].exists)
        XCTAssertFalse(app.buttons["Remove Question"].exists)
    }

    // MARK: Editor

    @MainActor
    func testQuestionBankStaysOpen() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "bank"])
        let prepared = app.buttons["What does a PHP session store?"]
        XCTAssertTrue(prepared.waitForExistence(timeout: 20))
        prepared.tap()
        XCTAssertTrue(app.images["Asked"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Add Question"].exists)

        let field = app.textFields["Type a new question"]
        field.tap()
        field.typeText("What is a cookie?")
        app.buttons["Add"].tap()
        XCTAssertEqual(field.value as? String, "Type a new question")
        XCTAssertTrue(app.staticTexts["What is a cookie?"].exists)

        // The keyboard has a "Done" key too; the sheet's own is in its navigation bar.
        app.navigationBars["Add Question"].buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["What is a cookie?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["What does a PHP session store?"].exists)
    }

    @MainActor
    func testScoreInOneTap() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "bank"])
        let prepared = app.buttons["What does a PHP session store?"]
        XCTAssertTrue(prepared.waitForExistence(timeout: 20))
        prepared.tap()
        app.buttons["Done"].tap()
        let score = app.buttons["Score 7"]
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        score.tap()
        XCTAssertEqual(app.buttons["saveDefense"].label, "Save")
    }

    @MainActor
    func testGradeOnlyDefenseSaves() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "editor"])
        let grade = app.buttons["Grade 9"]
        XCTAssertTrue(grade.waitForExistence(timeout: 20))
        grade.tap()
        app.buttons["saveDefense"].tap()
        XCTAssertTrue(app.buttons["saveDefense"].waitForNonExistence(timeout: 5))
        let attempt = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Attempt 1", "grade 9")).firstMatch
        XCTAssertTrue(attempt.waitForExistence(timeout: 5))
    }

    // MARK: Steps

    @MainActor
    private func openSubject(in app: XCUIApplication) {
        let subject = app.buttons.matching(identifier: "subjectRow").firstMatch
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        subject.tap()
    }

    /// The roster's row of the Student: the list cell holding their name.
    @MainActor
    private func rosterRow(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label == %@", name)).firstMatch
    }

    @MainActor
    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !element.isHittable, swipes < 8 {
            app.swipeUp(velocity: .slow)
            swipes += 1
        }
    }
}
