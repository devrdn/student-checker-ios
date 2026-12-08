import Foundation
import Testing
@testable import MobileApp

@MainActor
struct SummaryLayoutTests {
    /// A Subject with Students Shevchenko and Antonenko and Works Lab 1, Coursework, Lab 2, pulled into the app.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var summary: String { world.sheet(.summary) }

        func studentID(_ fullName: String) throws -> String {
            try #require(session.students(subjectID: subject.id).first { $0.fullName == fullName }).id.uuidString
        }

        func workID(_ name: String) throws -> String {
            try #require(session.works(subjectID: subject.id).first { $0.name == name }).id.uuidString
        }

        func summaryRows() -> [[String]] { sheets.rows(summary, in: spreadsheet) }

        func cell(_ a1: String) -> FakeCell { sheets.cell(summary, a1, in: spreadsheet) }
    }

    private func setUp(works: [[String]] = [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]) async throws -> Setup {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: works
        )
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet)
    }

    private func labTotal(_ range: String) -> CellContent {
        .formula("=IFERROR(AVERAGE(\(range)),\"\")")
    }

    @Test func layoutAfterPull() async throws {
        let s = try await setUp()

        #expect(s.summaryRows() == [
            ["ID", "", "", try s.workID("Lab 1"), try s.workID("Lab 2"), "LAB_TOTAL", try s.workID("Coursework")],
            ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab Total", "Coursework"],
            [try s.studentID("Antonenko Ivan"), "Antonenko Ivan", "21-2"],
            [try s.studentID("Shevchenko Taras"), "Shevchenko Taras", "21-1"],
        ])
        #expect(s.cell("F3").content == labTotal("D3:E3"))
        #expect(s.cell("F4").content == labTotal("D4:E4"))
    }

    @Test func newLabInsertsColumnAndKeepsTeacherCells() async throws {
        let s = try await setUp()
        s.sheets.teacherSetBackground(.custom("green"), "E3", sheet: s.summary, in: s.spreadsheet)
        s.sheets.teacherSetOtherFormatting("bold", "E3", sheet: s.summary, in: s.spreadsheet)

        _ = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()

        #expect(s.summaryRows()[1] == ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab 3", "Lab Total", "Coursework"])
        #expect(s.cell("E3").background == .custom("green"))
        #expect(s.cell("E3").otherFormatting == "bold")
        #expect(s.cell("G3").content == labTotal("D3:F3"))
    }

    @Test func labTotalCoversANewLabAfterSheetsRewritesTheOldFormula() async throws {
        let s = try await setUp(works: [["", "Lab 1", "Lab"], ["", "Lab 2", "Lab"]])
        #expect(s.cell("F3").content == labTotal("D3:E3"))

        _ = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()

        // Sheets leaves D3:E3 as it was when the column goes in right after the range, so the app must write it again.
        #expect(s.summaryRows()[1] == ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab 3", "Lab Total"])
        #expect(s.cell("G3").content == labTotal("D3:F3"))
        #expect(s.cell("G4").content == labTotal("D4:F4"))
    }

    @Test func labTotalIsWrittenAgainWhenReorderedLabsLeaveItsTextAsTheTarget() async throws {
        let s = try await setUp(works: [["", "Lab 1", "Lab"], ["", "Lab 2", "Lab"]])
        // Works sheet: header, Lab 1, Lab 2.
        s.sheets.teacherMoveRow(from: 2, to: 1, sheet: s.world.sheet(.works), in: s.spreadsheet)

        try await s.session.syncNow()

        // The columns moved, and Sheets turned D3:E3 into E3:D3; the app's text for the new order is D3:E3 again.
        #expect(Array(s.summaryRows()[1][3...4]) == ["Lab 2", "Lab 1"])
        #expect(s.cell("F3").content == labTotal("D3:E3"))
        #expect(s.cell("F4").content == labTotal("D4:E4"))
    }

    @Test func reorderedWorksMoveColumns() async throws {
        let s = try await setUp()
        s.sheets.teacherSetBackground(.custom("red"), "D3", sheet: s.summary, in: s.spreadsheet)
        // Works sheet: header, Lab 1, Coursework, Lab 2.
        s.sheets.teacherMoveRow(from: 3, to: 1, sheet: s.world.sheet(.works), in: s.spreadsheet)

        try await s.session.syncNow()

        #expect(Array(s.summaryRows()[1][3...4]) == ["Lab 2", "Lab 1"])
        #expect(s.cell("E3").background == .custom("red"))
    }

    @Test func labTotalOverrideStays() async throws {
        let s = try await setUp()
        s.sheets.teacherSetCell(.number(9), "F3", sheet: s.summary, in: s.spreadsheet)

        _ = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()

        #expect(s.cell("G3").content == .number(9))
        #expect(s.cell("G4").content == labTotal("D4:F4"))
    }

    @Test func newStudentRowInsertedSorted() async throws {
        let s = try await setUp()

        let kovalenko = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kovalenko Olha", group: "21-1", subgroup: nil)
        await s.session.waitForPushes()

        let studentRows = Array(s.summaryRows().dropFirst(2))
        #expect(studentRows.map { $0[1] } == ["Antonenko Ivan", "Kovalenko Olha", "Shevchenko Taras"])
        #expect(studentRows[1] == [kovalenko.id.uuidString, "Kovalenko Olha", "21-1"])
        #expect(s.cell("F4").content == labTotal("D4:E4"))
    }

    @Test func renamedStudentMovesRow() async throws {
        let s = try await setUp()
        let antonenkoID = try s.studentID("Antonenko Ivan")
        s.sheets.teacherSetBackground(.custom("blue"), "D3", sheet: s.summary, in: s.spreadsheet)
        // Students sheet: header, Shevchenko, Antonenko.
        s.sheets.teacherSetCell(.text("Yaremenko Ivan"), "B3", sheet: s.world.sheet(.students), in: s.spreadsheet)

        try await s.session.syncNow()

        let studentRows = Array(s.summaryRows().dropFirst(2))
        #expect(studentRows == [
            [try s.studentID("Shevchenko Taras"), "Shevchenko Taras", "21-1"],
            [antonenkoID, "Yaremenko Ivan", "21-2"],
        ])
        #expect(s.cell("D4").background == .custom("blue"))
    }

    @Test func removedStudentRowDeleted() async throws {
        let s = try await setUp()
        let antonenkoID = try s.studentID("Antonenko Ivan")
        // Students sheet: header, Shevchenko, Antonenko.
        s.sheets.teacherDeleteRow(at: 1, sheet: s.world.sheet(.students), in: s.spreadsheet)

        try await s.session.syncNow()

        let studentRows = Array(s.summaryRows().dropFirst(2))
        #expect(studentRows == [[antonenkoID, "Antonenko Ivan", "21-2"]])
    }

    @Test func foreignCellsUntouched() async throws {
        let s = try await setUp()
        // The block is D…G (Lab 1, Lab 2, Lab Total, Coursework) and rows 3…4.
        s.sheets.teacherSetCell(.text("Notes"), "H2", sheet: s.summary, in: s.spreadsheet)
        s.sheets.teacherSetCell(.text("x"), "H3", sheet: s.summary, in: s.spreadsheet)
        s.sheets.teacherAppendRow(["", "Comment"], sheet: s.summary, in: s.spreadsheet)
        #expect(s.cell("B5").content == .text("Comment"))

        _ = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        _ = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kovalenko Olha", group: "21-1", subgroup: nil)
        await s.session.waitForPushes()

        #expect(s.cell("I2").content == .text("Notes"))
        #expect(s.cell("I3").content == .text("x"))
        #expect(s.summaryRows()[5] == ["", "Comment"])
        #expect(s.summaryRows()[0].count == 8)
    }

    @Test func noLabsFormula() async throws {
        let s = try await setUp(works: [["", "Coursework", "Individual"]])

        #expect(s.summaryRows()[1] == ["", "Full Name", "Group", "Lab Total", "Coursework"])
        #expect(s.cell("D3").content == .formula("=IFERROR(AVERAGE(\"\"),\"\")"))
        #expect(s.cell("D4").content == .formula("=IFERROR(AVERAGE(\"\"),\"\")"))
    }

    // MARK: Failures and the teacher's own changes

    @Test func lostInsertResponseLeavesNoDuplicates() async throws {
        let s = try await setUp()

        s.sheets.failNextBatchAfterApplying = true
        let lab3 = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()
        try await s.session.syncNow()
        s.sheets.failNextBatchAfterApplying = true
        let kovalenko = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kovalenko Olha", group: "21-1", subgroup: nil)
        await s.session.waitForPushes()
        try await s.session.syncNow()

        let rows = s.summaryRows()
        #expect(rows[0].dropFirst(3).filter { !$0.isEmpty } == [
            try s.workID("Lab 1"), try s.workID("Lab 2"), lab3.id.uuidString, "LAB_TOTAL", try s.workID("Coursework"),
        ])
        #expect(rows[1].dropFirst(3).filter { !$0.isEmpty } == ["Lab 1", "Lab 2", "Lab 3", "Lab Total", "Coursework"])
        #expect(rows.dropFirst(2).compactMap(\.first).filter { !$0.isEmpty } == [
            try s.studentID("Antonenko Ivan"), kovalenko.id.uuidString, try s.studentID("Shevchenko Taras"),
        ])
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func failedLayoutBatchLeavesSummaryAsItWas() async throws {
        let s = try await setUp()
        let before = s.summaryRows()
        s.sheets.failNextBatchBeforeApplying = true

        let lab3 = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()

        #expect(s.summaryRows() == before)
        #expect(s.session.hasPendingChanges(subjectID: s.subject.id))
        try await s.session.syncNow()
        #expect(s.summaryRows()[0].filter { $0 == lab3.id.uuidString }.count == 1)
        #expect(s.summaryRows()[1] == ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab 3", "Lab Total", "Coursework"])
    }

    @Test func copiedSummaryRowIsLeftAlone() async throws {
        let s = try await setUp()
        s.sheets.teacherAppendRow([try s.studentID("Antonenko Ivan"), "Antonenko Ivan", "21-2"], sheet: s.summary, in: s.spreadsheet)
        let before = s.summaryRows()
        let batches = s.sheets.writeBatchCount

        try await s.session.syncNow()

        #expect(s.summaryRows() == before)
        #expect(s.sheets.writeBatchCount == batches)
    }

    @Test func deletedHiddenRowStopsLayout() async throws {
        try await expectDamagedSummaryLeftAlone(redCellAfterDamage: "D2") { s in
            s.sheets.teacherDeleteRow(at: 0, sheet: s.summary, in: s.spreadsheet)
        }
    }

    @Test func deletedHeaderRowStopsLayout() async throws {
        try await expectDamagedSummaryLeftAlone(redCellAfterDamage: "D2") { s in
            s.sheets.teacherDeleteRow(at: 1, sheet: s.summary, in: s.spreadsheet)
        }
    }

    @Test func deletedGroupColumnStopsLayout() async throws {
        try await expectDamagedSummaryLeftAlone(redCellAfterDamage: "C3") { s in
            s.sheets.teacherDeleteColumn(at: 2, sheet: s.summary, in: s.spreadsheet)
        }
    }

    /// The teacher damages the Summary's headers and adds a Student: sync fails and the Summary keeps every cell.
    /// The Lab 1 cell of the first Student (D3 before the damage) is red.
    private func expectDamagedSummaryLeftAlone(redCellAfterDamage redCell: String, damage: (Setup) -> Void) async throws {
        let s = try await setUp()
        s.sheets.teacherSetBackground(.custom("red"), "D3", sheet: s.summary, in: s.spreadsheet)
        damage(s)
        s.sheets.teacherAppendRow(["", "Kovalenko Olha", "21-1"], sheet: s.world.sheet(.students), in: s.spreadsheet)
        let before = s.summaryRows()

        await #expect(throws: TeacherSessionError.summaryLayoutDamaged) {
            try await s.session.syncNow()
        }

        #expect(s.summaryRows() == before)
        #expect(s.cell(redCell).background == .custom("red"))
    }

    @Test func emptiedSummaryIsRebuilt() async throws {
        let s = try await setUp()
        // Sheets never lets the teacher delete every row of a sheet, so some blank rows are left under the content.
        for _ in 0..<5 { s.sheets.teacherInsertRow(at: s.summaryRows().count, sheet: s.summary, in: s.spreadsheet) }
        for _ in s.summaryRows() {
            s.sheets.teacherDeleteRow(at: 0, sheet: s.summary, in: s.spreadsheet)
        }
        #expect(s.summaryRows().isEmpty)

        try await s.session.syncNow()

        #expect(s.summaryRows() == [
            ["ID", "", "", try s.workID("Lab 1"), try s.workID("Lab 2"), "LAB_TOTAL", try s.workID("Coursework")],
            ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab Total", "Coursework"],
            [try s.studentID("Antonenko Ivan"), "Antonenko Ivan", "21-2"],
            [try s.studentID("Shevchenko Taras"), "Shevchenko Taras", "21-1"],
        ])
        #expect(s.cell("F3").content == labTotal("D3:E3"))
        #expect(s.cell("F4").content == labTotal("D4:E4"))
    }

    @Test func teacherColumnInsideBlockStays() async throws {
        let s = try await setUp()
        // Between Lab 2 (E) and Lab Total (F).
        s.sheets.teacherInsertColumn(at: 5, sheet: s.summary, in: s.spreadsheet)
        s.sheets.teacherSetCell(.text("Final"), "F2", sheet: s.summary, in: s.spreadsheet)
        s.sheets.teacherSetCell(.number(8), "F3", sheet: s.summary, in: s.spreadsheet)

        let lab3 = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        try await s.session.syncNow()

        // Lab 3 goes right after Lab 2, so "Final" stays outside the Lab Total range.
        let rows = s.summaryRows()
        #expect(rows[0] == ["ID", "", "", try s.workID("Lab 1"), try s.workID("Lab 2"), lab3.id.uuidString, "", "LAB_TOTAL", try s.workID("Coursework")])
        #expect(rows[1] == ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab 3", "Final", "Lab Total", "Coursework"])
        #expect(s.cell("G3").content == .number(8))
        #expect(s.cell("H3").content == labTotal("D3:F3"))
    }

    @Test func teacherRowInsideBlockStays() async throws {
        let s = try await setUp()
        // Between Antonenko (row 3) and Shevchenko (row 4).
        s.sheets.teacherInsertRow(at: 3, sheet: s.summary, in: s.spreadsheet)

        let kovalenko = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kovalenko Olha", group: "21-1", subgroup: nil)
        try await s.session.syncNow()

        // Kovalenko goes right after Antonenko; the teacher's row stays, now before Shevchenko.
        #expect(Array(s.summaryRows().dropFirst(2)) == [
            [try s.studentID("Antonenko Ivan"), "Antonenko Ivan", "21-2"],
            [kovalenko.id.uuidString, "Kovalenko Olha", "21-1"],
            [],
            [try s.studentID("Shevchenko Taras"), "Shevchenko Taras", "21-1"],
        ])
        #expect(s.cell("F4").content == labTotal("D4:E4"))
        #expect(s.cell("F6").content == labTotal("D6:E6"))
    }
}
