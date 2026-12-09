import Foundation
import Testing
@testable import MobileApp

@MainActor
struct ConnectingSubjectTests {
    private let allSheets = ["Students", "Works", "Questions", "Journal", "Summary"]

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
        #expect(world.sheets.sheetTitles(of: id) == allSheets)
        #expect(world.sheets.rows("Journal", in: id)[0] == [
            "Defense ID", "Date", "Student ID", "Student", "Group", "Subgroup",
            "Work", "Attempt", "Grade", "Answered", "Questions", "Comments",
        ])
        #expect(world.sheets.rows("Summary", in: id) == [
            ["ID", "", "", "LAB_TOTAL"],
            ["", "Full Name", "Group", "Lab Total"],
        ])
        for sheet in allSheets {
            #expect(world.sheets.isColumnHidden(0, sheet: sheet, in: id))
        }
        #expect(world.sheets.isColumnHidden(2, sheet: "Journal", in: id))
        #expect(!world.sheets.isColumnHidden(1, sheet: "Journal", in: id))
        #expect(world.sheets.isRowHidden(0, sheet: "Summary", in: id))
        #expect(!world.sheets.isRowHidden(1, sheet: "Summary", in: id))
        #expect(world.session.spreadsheetURL(subjectID: subject.id) == world.sheets.url(of: id))
    }

    @Test func createdSheetsKeepGroupAndSubgroupAsText() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)

        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        let expected: [String: Set<Int>] = ["Students": [2, 3], "Works": [], "Questions": [], "Journal": [4, 5], "Summary": [2]]
        for (sheet, columns) in expected {
            let text = (0..<12).filter { world.sheets.isTextColumn($0, sheet: sheet, in: id) }
            #expect(Set(text) == columns, "\(sheet)")
        }
    }

    @Test func sheetsAddedToASharedSpreadsheetKeepGroupAndSubgroupAsText() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)

        #expect(world.sheets.isTextColumn(2, sheet: "Web development - Students", in: id))
        #expect(world.sheets.isTextColumn(3, sheet: "Web development - Students", in: id))
        #expect(!world.sheets.isTextColumn(1, sheet: "Web development - Students", in: id))
    }

    @Test func twoSubjectsShareExistingSpreadsheet() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
        world.sheets.addTeacherSheet("Notes", rows: [["a", "b"], ["c"]], in: id)
        let web = try world.session.createSubject(name: "Web development")
        let db = try world.session.createSubject(name: "Databases")
        try await world.session.connectToExistingSpreadsheet(subjectID: web.id, spreadsheetID: id)
        try await world.session.connectToExistingSpreadsheet(subjectID: db.id, spreadsheetID: id)

        let expected = ["Notes"]
            + allSheets.map { "Web development - \($0)" }
            + allSheets.map { "Databases - \($0)" }
        #expect(world.sheets.sheetTitles(of: id) == expected)
        #expect(world.sheets.rows("Notes", in: id) == [["a", "b"], ["c"]])
    }

    @Test func secondSubjectConnectingToAnotherSubjectsSpreadsheetGetsPrefixedSheets() async throws {
        let world = try TestWorld()
        let (_, id) = try await world.connectedSubject("Algorithms", students: [["", "Shevchenko Taras", "21-1"]])
        let databases = try world.session.createSubject(name: "Databases")

        try await world.session.connectToExistingSpreadsheet(subjectID: databases.id, spreadsheetID: id)

        #expect(world.sheets.sheetTitles(of: id) == allSheets + allSheets.map { "Databases - \($0)" })
        #expect(world.session.subjects[1].connection?.sheetPrefix == "Databases")
        #expect(world.sheets.rows("Students", in: id).dropFirst().map { $0[1] } == ["Shevchenko Taras"])
        #expect(world.session.students(subjectID: databases.id).isEmpty)
    }

    @Test func connectingToAnAppSpreadsheetWhoseTitleIsTheSubjectsNameReusesItsSheets() async throws {
        let world = try TestWorld()
        let (first, id) = try await world.connectedSubject("Algorithms", students: [["", "Shevchenko Taras", "21-1"]])
        try world.session.removeSubject(subjectID: first.id)
        let again = try world.session.createSubject(name: "algorithms")

        try await world.session.connectToExistingSpreadsheet(subjectID: again.id, spreadsheetID: id)

        #expect(world.sheets.sheetTitles(of: id) == allSheets)
        #expect(world.session.subjects[0].connection?.sheetPrefix == nil)
        #expect(world.session.students(subjectID: again.id).map(\.fullName) == ["Shevchenko Taras"])
    }

    @Test func newSpreadsheetIsCreatedWithItsFiveSheetsInOneRequest() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")

        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)

        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        #expect(world.sheets.sheetTitles(of: id) == allSheets)
        // Nothing is written after the creation: an empty Subject has no Summary layout to write.
        #expect(world.sheets.writeBatches.first == [])
        #expect(world.sheets.writeBatchCount == 1)
    }

    @Test func reconnectDoesNotDuplicateSheets() async throws {
        let world = try TestWorld()
        let id = world.sheets.makeSpreadsheet(title: "Teaching")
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
        #expect(world.sheets.sheetTitles(of: id).count == 5)
        #expect(world.sheets.sheetTitles(of: id) == allSheets.map { "Web development - \($0)" })
    }

    @Test func reconnectToCreatedSpreadsheetUsesItsSheets() async throws {
        let world = try TestWorld()
        let session = world.session
        let (subject, id) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let student = try #require(session.students(subjectID: subject.id).first)
        let lab1 = try #require(session.works(subjectID: subject.id).first)
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        let defense = try await session.recordDefense(studentID: student.id, questions: [], grade: 7, note: "")
        try await session.syncNow()
        try session.disconnect(subjectID: subject.id)

        try await session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: id)

        #expect(world.sheets.spreadsheetTitles == ["Web development"])
        #expect(world.sheets.sheetTitles(of: id) == allSheets)
        #expect(session.students(subjectID: subject.id) == [student])
        #expect(session.works(subjectID: subject.id) == [lab1])
        #expect(session.previousDefenses(studentID: student.id, workID: lab1.id).map(\.id) == [defense.id])
        #expect(world.sheets.rows("Journal", in: id).dropFirst().map(\.first) == [defense.id.uuidString])
        #expect(world.sheets.cell("Summary", "D3", in: id).content == .number(7))
    }

    @Test func disconnectKeepsSpreadsheet() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToNewSpreadsheet(subjectID: subject.id)
        let id = try #require(world.session.subjects[0].connection?.spreadsheetID)
        try world.session.disconnect(subjectID: subject.id)

        #expect(world.session.subjects[0].connection == nil)
        #expect(world.session.spreadsheetURL(subjectID: subject.id) == nil)
        #expect(world.sheets.sheetTitles(of: id) == allSheets)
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
