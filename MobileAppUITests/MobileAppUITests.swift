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

    /// A swiped attempt asks before it goes, naming the attempt and the Work.
    @MainActor
    func testDeleteAnAttemptNamesIt() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "student"])
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 1")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        first.swipeLeft()
        app.buttons["Delete"].tap()
        let confirm = app.sheets.buttons["Delete Defense"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.sheets.staticTexts["Delete Attempt 1 of Lab 1?"].exists)
        confirm.tap()
        // The grade-6 attempt is now the only one.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 2")).firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "grade 6")).firstMatch.exists)
    }

    @MainActor
    func testRemoveAStudentFromTheirScreen() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "student"])
        let more = app.buttons["moreMenu"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        app.buttons["Remove Student"].tap()
        // The dialog's button, not the closing menu's item of the same name.
        let confirm = app.sheets.buttons["Remove Student"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "groupMenu").firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(rosterRow("Ivanova Anna", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Petrov Ivan"].exists)
        XCTAssertFalse(rosterRow("Petrov Ivan", in: app).exists)
    }

    /// A Student who never defended leaves with their screen; the roster stays (the screen is popped once, not twice).
    @MainActor
    func testRemoveAStudentWithoutDefensesFromTheirScreen() throws {
        let app = launch(arguments: ["-UITestOpen", "student"])
        XCTAssertTrue(app.staticTexts["Not defended yet"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["moreMenu"].tap()
        app.buttons["Remove Student"].tap()
        let confirm = app.sheets.buttons["Remove Student"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "groupMenu").firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(rosterRow("Ivanova Anna", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(rosterRow("Petrov Ivan", in: app).exists)
        // Still on the roster a moment later: no second pop to the Subjects.
        sleep(1)
        XCTAssertTrue(app.buttons.matching(identifier: "groupMenu").firstMatch.exists)
    }

    /// A chip tapped in a search result opens the editor without the search keyboard; after Save the search is
    /// cleared, so the whole Group is back for the next Student.
    @MainActor
    func testChipFromASearchResultLeavesNoKeyboard() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "roster"])
        let search = app.searchFields["Search Students"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        XCTAssertTrue(rosterRow("Ivanova Anna", in: app).waitForExistence(timeout: 20))
        search.tap()
        search.typeText("pet")
        XCTAssertTrue(rosterRow("Ivanova Anna", in: app).waitForNonExistence(timeout: 5))
        let chip = rosterRow("Petrov Ivan", in: app).buttons["Lab 2, not defended"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        chip.tap()
        XCTAssertTrue(app.buttons["saveDefense"].waitForExistence(timeout: 5))
        // With a hardware keyboard the simulator draws no software one, so check the field's focus as well.
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "The search keyboard is over the editor")
        XCTAssertFalse(hasKeyboardFocus(search), "The search field still takes the typing")

        app.buttons["Grade 9"].tap()
        app.buttons["saveDefense"].tap()
        XCTAssertTrue(app.buttons["saveDefense"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(rosterRow("Ivanova Anna", in: app).waitForExistence(timeout: 5), "The search was not cleared")
        XCTAssertFalse(hasKeyboardFocus(search))
    }

    @MainActor
    private func hasKeyboardFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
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

    // MARK: Lists

    @MainActor
    func testRemoveAPreparedQuestionInEditMode() throws {
        let app = launch(arguments: ["-UITestOpen", "questions"])
        let question = app.staticTexts["What does a PHP session store?"]
        XCTAssertTrue(question.waitForExistence(timeout: 20))
        app.buttons["Edit"].tap()
        let control = app.images["minus.circle.fill"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        control.tap()
        // The control reveals the row's own Remove button; it opens the same confirmation as a swipe.
        let reveal = app.buttons["Remove"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        // The dialog names the question and the Work.
        let confirm = app.alerts.buttons["Remove"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts.staticTexts["Remove “What does a PHP session store?” from Lab 1?"].exists)
        confirm.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testSkippedQuestionRowsAreListed() throws {
        let app = launch(arguments: ["-UITestSkippedQuestions", "-UITestOpen", "questions"])
        XCTAssertTrue(app.staticTexts["Row 4: no Work is named “Lab 9”."].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Row 5: the Text column is empty."].exists)
        let load = app.buttons["Load from Google Sheets"]
        if !load.exists {
            // A secondary action can sit in the navigation bar's overflow menu.
            app.navigationBars.buttons["More"].firstMatch.tap()
        }
        XCTAssertTrue(load.waitForExistence(timeout: 5))
    }

    @MainActor
    func testSignInNoticeShowsThenGoes() throws {
        let app = launch(arguments: ["-UITestSignInNotice"])
        let notice = app.staticTexts["Signed in as teacher@example.com"]
        XCTAssertTrue(notice.waitForExistence(timeout: 20))
        XCTAssertTrue(notice.waitForNonExistence(timeout: 6))
    }

    @MainActor
    func testBlankNamesAddNothing() throws {
        let app = launch()
        let subject = app.staticTexts["Web development"]
        XCTAssertTrue(subject.waitForExistence(timeout: 20))
        let subjectsBefore = app.buttons.matching(identifier: "subjectRow").count

        app.buttons["Add Subject"].firstMatch.tap()
        let subjectName = app.textFields["Name"]
        XCTAssertTrue(subjectName.waitForExistence(timeout: 5))
        subjectName.typeText("   \n")
        XCTAssertTrue(app.navigationBars["New Subject"].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["New Subject"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "subjectRow").count, subjectsBefore)

        app.terminate()
        let works = launch(arguments: ["-UITestOpen", "questions"])
        XCTAssertTrue(works.buttons["BackButton"].waitForExistence(timeout: 20))
        works.buttons["BackButton"].tap()
        XCTAssertTrue(works.navigationBars["Works"].waitForExistence(timeout: 5))
        let worksBefore = works.cells.count
        works.buttons["Add Work"].tap()
        let workName = works.textFields["Name"]
        XCTAssertTrue(workName.waitForExistence(timeout: 5))
        workName.typeText("   \n")
        XCTAssertTrue(works.navigationBars["Add Work"].exists)
        works.buttons["Cancel"].tap()
        XCTAssertTrue(works.navigationBars["Add Work"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(works.cells.count, worksBefore)
    }

    @MainActor
    func testImportNeedsAGroup() throws {
        let app = launch(arguments: ["-UITestOpen", "students"])
        let add = app.buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        app.buttons["Import List"].tap()
        let names = app.textViews["Full names"]
        XCTAssertTrue(names.waitForExistence(timeout: 5))
        names.tap()
        names.typeText("Bondar Oksana")
        XCTAssertFalse(app.buttons["Import"].isEnabled)
        XCTAssertTrue(app.staticTexts["Enter a Group first."].exists)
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

    /// In the bank's Edit mode the only confirming button is Edit's own Done.
    @MainActor
    func testBankEditModeHasOneDone() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "bank"])
        let edit = app.navigationBars["Add Question"].buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        XCTAssertEqual(app.navigationBars["Add Question"].buttons.matching(NSPredicate(format: "label == %@", "Done")).count, 1)
        edit.tap()
        let done = app.navigationBars["Add Question"].buttons.matching(NSPredicate(format: "label == %@", "Done"))
        XCTAssertTrue(done.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(done.count, 1)
        done.firstMatch.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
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
        // Every score is a full touch target: at least 44 × 44 pt (rounded: layout leaves a few ULPs off).
        for value in 1...10 {
            let frame = app.buttons["Score \(value)"].frame
            XCTAssertGreaterThanOrEqual(frame.width.rounded(), 44, "Score \(value) is \(frame.width) pt wide")
            XCTAssertGreaterThanOrEqual(frame.height.rounded(), 44, "Score \(value) is \(frame.height) pt high")
        }
        score.tap()
        XCTAssertEqual(app.buttons["saveDefense"].label, "Save")
    }

    @MainActor
    func testGradeChipsStayCappedAtTheLargestTextSize() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "editor",
                                     "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["saveDefense"].waitForExistence(timeout: 20))
        // The Form builds its rows lazily: scroll down to the Defense Grade.
        let none = app.buttons["No grade"]
        for _ in 0..<10 where !(none.exists && none.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(none.isHittable)
        // The bordered chip is the button: at most 60 pt high (`largestChipSide`), at least 44 pt.
        for chip in [none, app.buttons["Grade 5"]] {
            let height = chip.frame.height.rounded()
            XCTAssertLessThanOrEqual(height, 60, "\(chip.label) is \(chip.frame.height) pt high")
            XCTAssertGreaterThanOrEqual(height, 44, "\(chip.label) is \(chip.frame.height) pt high")
        }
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

    /// A chip opens a new attempt and says so; an earlier attempt listed in the editor opens that attempt for editing.
    @MainActor
    func testEditorSaysWhichAttemptAndOpensAnEarlierOne() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "roster"])
        let chip = rosterRow("Petrov Ivan", in: app).buttons["Lab 1, grade 6, attempt 2"]
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        chip.tap()
        XCTAssertTrue(app.staticTexts["New Defense · Attempt 3"].waitForExistence(timeout: 5))

        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 1")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        let editing = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Editing Attempt 1")).firstMatch
        XCTAssertTrue(editing.waitForExistence(timeout: 5))
        // Attempt 1 had two questions, one answered and one half.
        XCTAssertTrue(app.staticTexts["What is a cookie?"].exists)
    }

    @MainActor
    func testEditorGoesBackToTheNewAttempt() throws {
        let app = launch(arguments: ["-UITestDefenses", "-UITestOpen", "roster"])
        let chip = rosterRow("Petrov Ivan", in: app).buttons["Lab 1, grade 6, attempt 2"]
        XCTAssertTrue(chip.waitForExistence(timeout: 20))
        chip.tap()
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Attempt 1")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        let editing = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Editing Attempt 1")).firstMatch
        XCTAssertTrue(editing.waitForExistence(timeout: 5))

        // With a change made, going back asks first.
        app.buttons["Score 3"].firstMatch.tap()
        let back = app.buttons["New Defense · Attempt 3"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        let discard = app.buttons["Discard and Start Attempt 3"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()

        XCTAssertTrue(editing.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["New Defense · Attempt 3"].exists)
        XCTAssertFalse(app.staticTexts["What is a cookie?"].exists)
        XCTAssertFalse(app.buttons["New Defense · Attempt 3"].exists)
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
