import Foundation
import Testing
@testable import MobileApp

@MainActor
struct ConnectingSubjectTests {
    /// The service sheets' titles before version 3, and those of a Subject that took them over.
    private let bareSheets = ["Students", "Works", "Questions", "Journal"]

    /// A Subject's own service sheets: "<subject>-<Sheet>".
    private func serviceSheets(of subject: String = "Web development") -> [String] {
        bareSheets.map { "\(subject)-\($0)" }
    }

    /// A new spreadsheet's sheets: the visible "<subject>-No Group" and the four hidden service sheets.
    private func newSpreadsheetSheets(of subject: String = "Web development") -> [String] {
        ["\(subject)-No Group"] + serviceSheets(of: subject)
    }

    @Test func createSubjectTrimsName() throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "  Web development ")
        #expect(subject.name == "Web development")
        #expect(world.session.subjects.count == 1)
    }

    @Test func createSubjectRejectsEmptyAndDuplicate() throws {
        let world = try TestWorld()
        #expect(throws: TeacherSessionError.emptyName) {
            try world.session.createSubject(name: "  ")
        }
        try world.session.createSubject(name: "Web development")
        #expect(throws: TeacherSessionError.duplicateSubjectName) {
            try world.session.createSubject(name: "web DEVELOPMENT")
        }
    }

    @Test func connectToNewSpreadsheetCreatesSheets() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)

        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        #expect(world.sheets.spreadsheetTitles == ["Web development"])
        #expect(world.sheets.sheetTitles(of: id) == newSpreadsheetSheets())
        #expect(world.sheets.rows(world.sheet(.journal), in: id)[0] == [
            "Defense ID", "Date", "Student ID", "Student", "Group", "Subgroup",
            "Work", "Attempt", "Grade", "Answered", "Questions", "Comments",
        ])
        for sheet in serviceSheets() {
            #expect(world.sheets.isColumnHidden(0, sheet: sheet, in: id))
        }
        #expect(world.sheets.isColumnHidden(2, sheet: world.sheet(.journal), in: id))
        #expect(!world.sheets.isColumnHidden(1, sheet: world.sheet(.journal), in: id))
        #expect(world.session.spreadsheetURL(subjectID: subject.id) == world.sheets.url(of: id))
    }

    @Test func newSpreadsheetHasHiddenPrefixedServiceSheetsAndOneVisibleNoGroupSheet() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")

        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)

        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        #expect(world.sheets.sheetTitles(of: id) == [
            "Web development-No Group", "Web development-Students", "Web development-Works",
            "Web development-Questions", "Web development-Journal",
        ])
        #expect(!world.sheets.isSheetHidden("Web development-No Group", in: id))
        for sheet in serviceSheets() {
            #expect(world.sheets.isSheetHidden(sheet, in: id), "\(sheet)")
        }
        #expect(world.sheets.rows("Web development-No Group", in: id) == GroupSheetLayout.headerRows)
        #expect(world.session.subjects[0].connection?.titleStyle == .joined)
        #expect(world.session.subjects[0].connection?.sheetPrefix == "Web development")
        // One request creates the spreadsheet; an empty Subject has nothing to write.
        #expect(world.sheets.writeBatchCount == 1)
    }

    @Test func createdSheetsKeepGroupAndSubgroupAsText() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)

        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        let expected: [SheetKind: Set<Int>] = [.students: [2, 3], .works: [], .questions: [], .journal: [4, 5]]
        for (kind, columns) in expected {
            let text = (0..<12).filter { world.sheets.isTextColumn($0, sheet: world.sheet(kind), in: id) }
            #expect(Set(text) == columns, "\(kind)")
        }
    }

    @Test func sheetsAddedToASharedSpreadsheetKeepGroupAndSubgroupAsText() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
        world.sheets.addTeacherSheet("Notes", rows: [["a"]], in: id)
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)

        #expect(world.sheets.isTextColumn(2, sheet: world.sheet(.students), in: id))
        #expect(world.sheets.isTextColumn(3, sheet: world.sheet(.students), in: id))
        #expect(!world.sheets.isTextColumn(1, sheet: world.sheet(.students), in: id))
    }

    @Test func twoSubjectsShareExistingSpreadsheet() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
        world.sheets.addTeacherSheet("Notes", rows: [["a", "b"], ["c"]], in: id)
        let web = try world.session.createSubject(name: "Web development")
        let db = try world.session.createSubject(name: "Databases")
        try await world.session.connectToExistingSpreadsheet(subjectID: web.id, spreadsheetID: id)
        try await world.session.connectToExistingSpreadsheet(subjectID: db.id, spreadsheetID: id)

        #expect(world.sheets.sheetTitles(of: id) == ["Notes"] + serviceSheets(of: "Web development") + serviceSheets(of: "Databases"))
        #expect(world.sheets.rows("Notes", in: id) == [["a", "b"], ["c"]])
        #expect(!world.sheets.isSheetHidden("Notes", in: id))
    }

    @Test func sharedSpreadsheetGetsTheSubjectsOwnHiddenSheets() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Courses")
        let teacherRows = [["Student", "L1", "L2"], ["Shevchenko Taras", "5", "4"]]
        world.sheets.addTeacherSheet("Cloud_Computing_I2402", rows: teacherRows, in: id)
        let subject = try world.session.createSubject(name: "Algorithms")

        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)

        #expect(world.sheets.sheetTitles(of: id) == ["Cloud_Computing_I2402"] + serviceSheets(of: "Algorithms"))
        for sheet in serviceSheets(of: "Algorithms") {
            #expect(world.sheets.isSheetHidden(sheet, in: id), "\(sheet)")
        }
        #expect(!world.sheets.isSheetHidden("Cloud_Computing_I2402", in: id))
        #expect(world.sheets.rows("Cloud_Computing_I2402", in: id) == teacherRows)
        #expect(world.session.subjects[0].connection?.titleStyle == .joined)
        #expect(world.session.subjects[0].connection?.sheetPrefix == "Algorithms")
    }

    @Test func secondSubjectConnectingToAnotherSubjectsSpreadsheetGetsItsOwnSheets() async throws {
        let world = try TestWorld()
        let (_, id) = try await world.connectedSubject("Algorithms", students: [["", "Shevchenko Taras", "21-1"]])
        let databases = try world.session.createSubject(name: "Databases")

        try await world.session.connectToExistingSpreadsheet(subjectID: databases.id, spreadsheetID: id)

        #expect(world.sheets.sheetTitles(of: id)
                == newSpreadsheetSheets(of: "Algorithms") + ["Algorithms-21-1"] + serviceSheets(of: "Databases"))
        #expect(world.session.subjects[1].connection?.sheetPrefix == "Databases")
        #expect(world.sheets.rows(world.sheet(.students, of: "Algorithms"), in: id).dropFirst().map { $0[1] } == ["Shevchenko Taras"])
        #expect(world.session.students(subjectID: databases.id).isEmpty)
    }

    @Test func reconnectToAJoinedSpreadsheetReusesItsSheets() async throws {
        let world = try TestWorld()
        let (first, id) = try await world.connectedSubject("Algorithms", students: [["", "Shevchenko Taras", "21-1"]])
        try world.session.removeSubject(subjectID: first.id)
        let again = try world.session.createSubject(name: "algorithms")

        try await world.session.connectToExistingSpreadsheet(subjectID: again.id, spreadsheetID: id)

        #expect(world.sheets.sheetTitles(of: id) == newSpreadsheetSheets(of: "Algorithms") + ["Algorithms-21-1"])
        #expect(world.session.subjects[0].connection?.titleStyle == .joined)
        #expect(world.session.students(subjectID: again.id).map(\.fullName) == ["Shevchenko Taras"])
    }

    @Test func reconnectToALegacySpreadsheetKeepsItsTitles() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Web development")
        for kind in SheetKind.allCases {
            world.sheets.addTeacherSheet(kind.rawValue, rows: kind.headerRows, in: id)
        }
        world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: "Students", in: id)
        let summary = [["ID", "", "", "LAB_TOTAL"], ["", "Full Name", "Group", "Lab Total"]]
        world.sheets.addTeacherSheet("Summary", rows: summary, in: id)
        let subject = try world.session.createSubject(name: "Web development")

        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)
        try await world.session.syncNow()

        #expect(world.session.subjects[0].connection?.titleStyle == .spaced)
        #expect(world.session.subjects[0].connection?.sheetPrefix == nil)
        #expect(world.sheets.sheetTitles(of: id) == bareSheets + ["Summary", world.groupSheet("21-1")])
        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Shevchenko Taras"])
        #expect(world.sheets.rows("Summary", in: id) == summary)
        for sheet in bareSheets + ["Summary"] {
            #expect(!world.sheets.isSheetHidden(sheet, in: id), "\(sheet)")
        }
    }

    @Test func legacyPrefixedSheetsAreReused() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
        let legacy = bareSheets.map { "Algorithms - \($0)" }
        for (kind, title) in zip(SheetKind.allCases, legacy) {
            world.sheets.addTeacherSheet(title, rows: kind.headerRows, in: id)
        }
        world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: "Algorithms - Students", in: id)
        let subject = try world.session.createSubject(name: "Algorithms")

        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)

        #expect(world.session.subjects[0].connection?.titleStyle == .spaced)
        #expect(world.session.subjects[0].connection?.sheetPrefix == "Algorithms")
        #expect(world.sheets.sheetTitles(of: id) == legacy + [world.groupSheet("21-1", of: "Algorithms")])
        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Shevchenko Taras"])
    }

    @Test func aGroupNamedLikeAServiceSheetGetsItsOwnSheet() async throws {
        let world = try TestWorld()
        let (subject, id) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "Students"]])

        try await world.session.syncNow()

        let student = try #require(world.session.students(subjectID: subject.id).first)
        #expect(world.sheets.rows("Web development-Students (Group)", in: id).dropFirst(2) == [[student.id.uuidString, "Shevchenko Taras"]])
        #expect(world.sheets.rows(world.sheet(.students), in: id).dropFirst() == [[student.id.uuidString, "Shevchenko Taras", "Students"]])
    }

    @Test func reconnectDoesNotDuplicateSheets() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
        world.sheets.addTeacherSheet("Notes", rows: [["a"]], in: id)
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)
        await #expect(throws: TeacherSessionError.alreadyConnected) {
            try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)
        }
        await #expect(throws: TeacherSessionError.alreadyConnected) {
            try await world.session.connectToNewSpreadsheet(subjectID: subject.id)
        }
        try world.session.disconnect(subjectID: subject.id)
        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)
        #expect(world.sheets.sheetTitles(of: id) == ["Notes"] + serviceSheets())
    }

    @Test func reconnectToCreatedSpreadsheetUsesItsSheets() async throws {
        let world = try TestWorld()
        let session = world.session
        let (subject, id) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let student = try #require(session.students(subjectID: subject.id).first)
        let lab1 = try #require(session.works(subjectID: subject.id).first)
        let defense = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: student.id, questions: [], grade: 7, note: "")
        try await session.syncNow()
        try session.disconnect(subjectID: subject.id)

        try await session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)

        #expect(world.sheets.spreadsheetTitles == ["Web development"])
        #expect(world.sheets.sheetTitles(of: id) == newSpreadsheetSheets() + [world.groupSheet("21-1")])
        #expect(session.students(subjectID: subject.id) == [student])
        #expect(session.works(subjectID: subject.id) == [lab1])
        #expect(session.previousDefenses(subjectID: subject.id, studentID: student.id, workID: lab1.id).map(\.id) == [defense.id])
        #expect(world.sheets.rows(world.sheet(.journal), in: id).dropFirst().map(\.first) == [defense.id.uuidString])
        #expect(world.sheets.cell(world.groupSheet("21-1"), "C3", in: id).content == .number(7))
    }

    @Test func disconnectKeepsSpreadsheet() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)
        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        try world.session.disconnect(subjectID: subject.id)

        #expect(world.session.subjects[0].connection == nil)
        #expect(world.session.spreadsheetURL(subjectID: subject.id) == nil)
        #expect(world.sheets.sheetTitles(of: id) == newSpreadsheetSheets())
    }

    @Test func connectOfflineFails() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")
        world.sheets.isOffline = true
        await #expect(throws: GatewayError.offline) {
            try await world.session.connectToNewSpreadsheet(subjectID: subject.id)
        }
        #expect(world.session.subjects[0].connection == nil)
    }

    @Test func subjectsSurviveRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let world = try TestWorld(store: FileWorkingCopyStore(url: dir.appendingPathComponent("wc.json")))
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)

        try await world.restart()

        #expect(world.session.subjects.map(\.name) == ["Web development"])
        #expect(world.session.subjects[0].connection != nil)
    }
}
