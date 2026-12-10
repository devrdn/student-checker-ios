import Foundation
import Testing
@testable import MobileApp

@MainActor
struct GroupSheetsTests {
    /// A connected Subject: Shevchenko Taras and Bondar Oksana in 21-1, Antonenko Ivan in 21-2; Works Lab 1,
    /// Coursework (Individual) and Lab 2.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var g1: String { world.groupSheet("21-1") }
        var g2: String { world.groupSheet("21-2") }

        func student(_ fullName: String) throws -> Student {
            try #require(session.students(subjectID: subject.id).first { $0.fullName == fullName })
        }

        func work(_ name: String) throws -> Work {
            try #require(session.works(subjectID: subject.id).first { $0.name == name })
        }

        func rows(_ sheet: String) -> [[String]] { sheets.rows(sheet, in: spreadsheet) }

        func cell(_ sheet: String, _ a1: String) -> FakeCell { sheets.cell(sheet, a1, in: spreadsheet) }

        var titles: [String] { sheets.sheetTitles(of: spreadsheet) }

        /// The Students sheet's row of `fullName` (0-based).
        func studentsRow(_ fullName: String) throws -> Int {
            try #require(rows(world.sheet(.students)).firstIndex { $0.count > 1 && $0[1] == fullName })
        }
    }

    private func setUp() async throws -> Setup {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Bondar Oksana", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]
        )
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet)
    }

    @Test func eachGroupGetsItsOwnSheet() async throws {
        let s = try await setUp()
        let (lab1, lab2, coursework) = (try s.work("Lab 1").id.uuidString, try s.work("Lab 2").id.uuidString,
                                        try s.work("Coursework").id.uuidString)

        #expect(s.rows(s.g1) == [
            ["ID", "", lab1, lab2, "LAB_TOTAL", coursework],
            ["", "Full Name", "Lab 1", "Lab 2", "Lab Total", "Coursework"],
            [try s.student("Bondar Oksana").id.uuidString, "Bondar Oksana"],
            [try s.student("Shevchenko Taras").id.uuidString, "Shevchenko Taras"],
        ])
        #expect(s.cell(s.g1, "E3").content == .formula("=IFERROR(AVERAGE(C3:D3),\"\")"))
        #expect(s.sheets.isRowHidden(0, sheet: s.g1, in: s.spreadsheet))
        #expect(!s.sheets.isRowHidden(1, sheet: s.g1, in: s.spreadsheet))
        #expect(s.sheets.isColumnHidden(0, sheet: s.g1, in: s.spreadsheet))
        #expect(s.rows(s.g2).dropFirst(2).map { $0[1] } == ["Antonenko Ivan"])
        #expect(s.g1 == "Web development-21-1")
        #expect(!s.titles.contains("Summary"))
    }

    @Test func newGroupAddedInTheAppGetsANewSheet() async throws {
        let s = try await setUp()

        let kozak = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kozak Ivan", group: "21-3", subgroup: nil)
        await s.session.waitForPushes()

        #expect(s.rows("Web development-21-3").dropFirst(2) == [[kozak.id.uuidString, "Kozak Ivan"]])
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func groupTypedInTheStudentsSheetGetsASheetOnSync() async throws {
        let s = try await setUp()
        s.sheets.teacherAppendRow(["", "Kozak Ivan", "21-3"], sheet: s.world.sheet(.students), in: s.spreadsheet)

        try await s.session.syncNow()

        let kozak = try s.student("Kozak Ivan")
        #expect(s.rows(s.world.groupSheet("21-3")).dropFirst(2) == [[kozak.id.uuidString, "Kozak Ivan"]])
    }

    @Test func groupChangeMovesTheRowWithItsDefenses() async throws {
        let s = try await setUp()
        let shevchenko = try s.student("Shevchenko Taras")
        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: try s.work("Lab 1").id, studentID: shevchenko.id,
                                              questions: [], grade: 8, note: "Good")
        await s.session.waitForPushes()
        // G1: Bondar (row 3), Shevchenko (row 4); Lab 1 is column C.
        #expect(s.cell(s.g1, "C4").content == .number(8))
        s.sheets.teacherSetBackground(.custom("green"), "C4", sheet: s.g1, in: s.spreadsheet)

        s.sheets.teacherSetCell(.text("21-2"), "C\(try s.studentsRow("Shevchenko Taras") + 1)", sheet: s.world.sheet(.students),
                                in: s.spreadsheet)
        try await s.session.syncNow()

        #expect(!s.rows(s.g1).contains { $0.first == shevchenko.id.uuidString })
        // 21-2: Antonenko (row 3), Shevchenko (row 4).
        #expect(s.rows(s.g2)[3].prefix(2) == [shevchenko.id.uuidString, "Shevchenko Taras"])
        let moved = s.cell(s.g2, "C4")
        #expect(moved.content == .number(8))
        #expect(moved.note?.contains("Grade: 8") == true)
        #expect(moved.background == .none)
    }

    @Test func groupWithNoStudentsLeftKeepsItsSheet() async throws {
        let s = try await setUp()
        s.sheets.teacherAppendRow(["", "Notes for 21-2"], sheet: s.g2, in: s.spreadsheet)

        try await s.session.removeStudent(subjectID: s.subject.id, studentID: try s.student("Antonenko Ivan").id)
        await s.session.waitForPushes()

        #expect(s.titles.contains(s.g2))
        #expect(s.rows(s.g2).dropFirst(2).map { $0.count > 1 ? $0[1] : "" } == ["Notes for 21-2"])
        let header = s.rows(s.g2)[1]

        _ = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()

        #expect(s.rows(s.g1)[1] == ["", "Full Name", "Lab 1", "Lab 2", "Lab 3", "Lab Total", "Coursework"])
        #expect(s.rows(s.g2)[1] == header)
    }

    @Test func studentWithoutGroupGoesToNoGroupSheet() async throws {
        let s = try await setUp()
        s.sheets.teacherAppendRow(["", "Kozak Ivan", ""], sheet: s.world.sheet(.students), in: s.spreadsheet)

        try await s.session.syncNow()

        let kozak = try s.student("Kozak Ivan")
        #expect(s.rows("Web development-No Group").dropFirst(2) == [[kozak.id.uuidString, "Kozak Ivan"]])
    }

    @Test func oldSummaryIsLeftAlone() async throws {
        let world = try TestWorld()
        let spreadsheet = world.sheets.makeSpreadsheet(title: "Web development")
        for kind in SheetKind.allCases {
            world.sheets.addTeacherSheet(kind.rawValue, rows: kind.headerRows, in: spreadsheet)
        }
        let oldRows = [["ID", "", "", "LAB_TOTAL"], ["", "Full Name", "Group", "Lab Total"],
                       [UUID().uuidString, "Melnyk Petro", "21-1"]]
        world.sheets.addTeacherSheet("Summary", rows: oldRows, in: spreadsheet)
        let subject = try world.session.createSubject(name: "Web development")
        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: spreadsheet)
        #expect(world.session.subjects[0].connection?.sheetPrefix == nil)
        let cellsBefore = ["A1", "D1", "B2", "C3"].map { world.sheets.cell("Summary", $0, in: spreadsheet) }

        _ = try await world.session.addStudent(subjectID: subject.id, fullName: "Shevchenko Taras", group: "21-1", subgroup: nil)
        _ = try await world.session.addStudent(subjectID: subject.id, fullName: "Antonenko Ivan", group: "21-2", subgroup: nil)
        await world.session.waitForPushes()
        try await world.session.syncNow()

        #expect(world.sheets.rows("Summary", in: spreadsheet) == oldRows)
        #expect(["A1", "D1", "B2", "C3"].map { world.sheets.cell("Summary", $0, in: spreadsheet) } == cellsBefore)
        #expect(world.sheets.rows(world.groupSheet("21-1"), in: spreadsheet).dropFirst(2).map { $0[1] } == ["Shevchenko Taras"])
        #expect(world.sheets.rows(world.groupSheet("21-2"), in: spreadsheet).dropFirst(2).map { $0[1] } == ["Antonenko Ivan"])
    }

    @Test func teachersSheetWithAGroupSheetTitleIsNeverWritten() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        let title = "Web development-21-1"
        world.sheets.addTeacherSheet(title, rows: [["Name", "Score"]], in: spreadsheet)
        world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: world.sheet(.students), in: spreadsheet)

        await #expect(throws: TeacherSessionError.sheetLayoutDamaged(title)) {
            try await world.session.syncNow()
        }

        #expect(world.sheets.rows(title, in: spreadsheet) == [["Name", "Score"]])
        #expect(world.session.syncError(subjectID: subject.id) as? TeacherSessionError == .sheetLayoutDamaged(title))
    }

    @Test func groupSheetWhoseTitleDiffersOnlyInCaseIsReused() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(works: [["", "Lab 1", "Lab"]])
        world.sheets.addTeacherSheet("web development-21-1", rows: GroupSheetLayout.headerRows, in: spreadsheet)
        world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: world.sheet(.students), in: spreadsheet)

        try await world.session.syncNow()
        let shevchenko = try #require(world.session.students(subjectID: subject.id).first)
        _ = try await world.session.recordDefense(subjectID: subject.id, workID: try #require(world.session.works(subjectID: subject.id).first).id,
                                                  studentID: shevchenko.id, questions: [], grade: 7, note: "")
        await world.session.waitForPushes()

        #expect(world.sheets.sheetTitles(of: spreadsheet).filter { $0.lowercased() == "web development-21-1" } == ["web development-21-1"])
        #expect(world.sheets.rows("web development-21-1", in: spreadsheet).dropFirst(2).map { $0[1] } == ["Shevchenko Taras"])
        #expect(world.sheets.cell("web development-21-1", "C3", in: spreadsheet).content == .number(7))
        #expect(world.session.syncError(subjectID: subject.id) == nil)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func renamedGroupSheetIsRecreated() async throws {
        let s = try await setUp()
        let renamedRows = s.rows(s.g1)
        s.sheets.teacherRenameSheet(s.g1, to: "My 21-1", in: s.spreadsheet)

        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: try s.work("Lab 1").id,
                                              studentID: try s.student("Shevchenko Taras").id, questions: [], grade: 9, note: "")
        await s.session.waitForPushes()

        // G1: Bondar (row 3), Shevchenko (row 4); Lab 1 is column C.
        #expect(s.titles.contains(s.g1))
        #expect(s.cell(s.g1, "C4").content == .number(9))
        #expect(s.rows("My 21-1") == renamedRows)
        #expect(s.session.syncError(subjectID: s.subject.id) == nil)
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func groupsDifferingOnlyInCaseShareASheet() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [
            ["", "Shevchenko Taras", "ia-21"], ["", "Antonenko Ivan", "IA-21"],
        ])

        try await world.session.syncNow()

        // localizedStandardCompare puts "ia-21" before "IA-21".
        let titles = world.sheets.sheetTitles(of: spreadsheet).filter { $0.lowercased().hasPrefix("web development-ia") }
        #expect(titles == ["Web development-ia-21"])
        #expect(world.sheets.rows("Web development-ia-21", in: spreadsheet).dropFirst(2).map { $0[1] }
                == ["Antonenko Ivan", "Shevchenko Taras"])
        #expect(world.session.syncError(subjectID: subject.id) == nil)
    }

    @Test func restartStillClearsAGroupWhoseLastStudentLeft() async throws {
        let s = try await setUp()
        let antonenko = try s.student("Antonenko Ivan")
        s.sheets.isOffline = true
        try await s.session.removeStudent(subjectID: s.subject.id, studentID: antonenko.id)
        await s.session.waitForPushes()

        try await s.world.restart()
        s.sheets.isOffline = false
        try await s.world.session.syncNow()

        #expect(!s.rows(s.g2).contains { $0.first == antonenko.id.uuidString })
    }

    @Test func savingADefenseReadsEveryGroupSheetInOneRequest() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Antonenko Ivan", "21-2"], ["", "Kozak Ivan", "21-3"]],
            works: [["", "Lab 1", "Lab"]]
        )
        let student = try #require(world.session.students(subjectID: subject.id).first)
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        let reads = world.sheets.readCount, batches = world.sheets.writeBatchCount

        _ = try await world.session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: student.id,
                                                  questions: [], grade: 7, note: "")
        await world.session.waitForPushes()

        #expect(world.sheets.readCount - reads <= 2)
        #expect(world.sheets.writeBatchCount - batches <= 1)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }
}
