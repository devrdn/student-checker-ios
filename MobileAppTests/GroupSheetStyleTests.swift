import Foundation
import Testing
@testable import MobileApp

/// The look of the Group sheets (spec *Style*): set when the app creates a sheet, re-applied when a layout inserts
/// rows or columns into it, and never by a Defense.
@MainActor
struct GroupSheetStyleTests {
    /// A connected Subject: Shevchenko Taras and Bondar Oksana in 21-1, Antonenko Ivan in 21-2; Works Lab 1 and Lab 2.
    @MainActor private struct Setup {
        let world: TestWorld
        let subject: Subject
        let spreadsheet: SpreadsheetID
        var session: TeacherSession { world.session }
        var sheets: InMemorySubjectSpreadsheet { world.sheets }
        var g1: String { world.groupSheet("21-1") }

        func style(_ sheet: String) -> FakeSheetStyle? { sheets.sheetStyle(sheet, in: spreadsheet) }

        func grid(_ sheet: String) -> GridSize { sheets.gridSize(sheet, in: spreadsheet) }

        func work(_ name: String) throws -> Work {
            try #require(session.works(subjectID: subject.id).first { $0.name == name })
        }

        func student(_ fullName: String) throws -> Student {
            try #require(session.students(subjectID: subject.id).first { $0.fullName == fullName })
        }
    }

    private func setUp() async throws -> Setup {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Bondar Oksana", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Lab 2", "Lab"]]
        )
        return Setup(world: world, subject: subject, spreadsheet: spreadsheet)
    }

    /// The style a Group sheet gets, its cell formats covering `grid`. Its header rows are frozen once it has a
    /// Student row (Sheets refuses to freeze every visible row).
    private func expectedStyle(_ grid: GridSize, frozenRows: Int = 2) -> FakeSheetStyle {
        FakeSheetStyle(headerFill: "#356854", headerText: "#FFFFFF", isHeaderBold: true, fontFamily: "Roboto Mono",
                       bandColors: ["#FFFFFF", "#F6F8FA"], filterFromRow: 1, frozenRows: frozenRows, frozenColumns: 2,
                       formattedGrid: grid)
    }

    @Test func newGroupSheetIsStyled() async throws {
        let s = try await setUp()

        #expect(s.style(s.g1) == expectedStyle(s.grid(s.g1)))
        #expect(s.grid(s.g1) == GridSize(rows: 4, columns: 5))
        #expect(s.sheets.headerLook(s.g1, in: s.spreadsheet) == FakeHeaderLook(fill: "#356854", text: "#FFFFFF", isBold: true))
        #expect(s.style(s.world.groupSheet("21-2")) == expectedStyle(s.grid(s.world.groupSheet("21-2"))))
    }

    @Test func noGroupSheetOfANewSpreadsheetIsStyled() async throws {
        let world = try TestWorld()
        let (_, spreadsheet) = try await world.connectedSubject()
        let noGroup = world.groupSheet("")

        #expect(world.sheets.sheetStyle(noGroup, in: spreadsheet)
                == expectedStyle(world.sheets.gridSize(noGroup, in: spreadsheet), frozenRows: 0))
    }

    @Test func firstStudentRowFreezesTheHeaderRows() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        let noGroup = world.groupSheet("")

        #expect(world.sheets.sheetStyle(noGroup, in: spreadsheet)?.frozenRows == 0)
        world.sheets.teacherAppendRow(["", "Kozak Ivan", ""], sheet: world.sheet(.students), in: spreadsheet)

        try await world.session.syncNow()

        #expect(world.sheets.rows(noGroup, in: spreadsheet).dropFirst(2).map { $0[1] } == ["Kozak Ivan"])
        #expect(world.sheets.sheetStyle(noGroup, in: spreadsheet)?.frozenRows == 2)
        #expect(world.sheets.rowFreezes == [noGroup])
        #expect(world.session.syncError(subjectID: subject.id) == nil)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func laterRowsAndDefensesSendNoFreeze() async throws {
        let s = try await setUp()
        let freezes = s.sheets.rowFreezes

        _ = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kozak Ivan", group: "21-1", subgroup: nil)
        await s.session.waitForPushes()
        let reads = s.sheets.readCount, batches = s.sheets.writeBatchCount
        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: try s.work("Lab 1").id,
                                              studentID: try s.student("Bondar Oksana").id, questions: [], grade: 8, note: "")
        await s.session.waitForPushes()

        #expect(s.sheets.rowFreezes == freezes)
        #expect(s.style(s.g1)?.frozenRows == 2)
        #expect(s.sheets.readCount - reads <= 2)
        #expect(s.sheets.writeBatchCount - batches <= 1)
    }

    @Test func lastStudentLeavingUnfreezesTheHeaderRows() async throws {
        let s = try await setUp()
        let g2 = s.world.groupSheet("21-2")

        try await s.session.removeStudent(subjectID: s.subject.id, studentID: try s.student("Antonenko Ivan").id)
        await s.session.waitForPushes()

        // Sheets refuses to delete the last row below frozen ones, so the header rows are unfrozen first.
        #expect(s.sheets.rows(g2, in: s.spreadsheet).count == 2)
        #expect(s.style(g2)?.frozenRows == 0)
        #expect(s.session.syncError(subjectID: s.subject.id) == nil)
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))

        _ = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kozak Ivan", group: "21-2", subgroup: nil)
        await s.session.waitForPushes()

        #expect(s.style(g2)?.frozenRows == 2)
        #expect(!s.session.hasPendingChanges(subjectID: s.subject.id))
    }

    @Test func serviceSheetsAreNotStyled() async throws {
        let s = try await setUp()

        for kind in SheetKind.allCases {
            #expect(s.style(s.world.sheet(kind)) == nil)
            #expect(s.sheets.headerLook(s.world.sheet(kind), in: s.spreadsheet) == FakeHeaderLook(fill: nil, text: nil, isBold: false))
        }
        // Nothing but Group sheets was restyled or frozen.
        let groupSheets: Set = [s.g1, s.world.groupSheet("21-2")]
        #expect(!s.sheets.restyles.isEmpty)
        #expect(Set(s.sheets.restyles).isSubset(of: groupSheets))
        #expect(!s.sheets.rowFreezes.isEmpty)
        #expect(Set(s.sheets.rowFreezes).isSubset(of: groupSheets))
    }

    @Test func headerOfAGroupSheetWithoutBandingStaysReadable() async throws {
        let world = try TestWorld()
        let (_, spreadsheet) = try await world.connectedSubject(works: [["", "Lab 1", "Lab"]])
        // The app's header rows but no banding: a sheet whose styling never reached Google, or the teacher's own
        // under a title differing only in case.
        let title = "web development-21-1"
        world.sheets.addTeacherSheet(title, rows: GroupSheetLayout.headerRows, in: spreadsheet)
        world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: world.sheet(.students), in: spreadsheet)

        try await world.session.syncNow()

        #expect(world.sheets.restyles.contains(title))
        #expect(world.sheets.sheetStyle(title, in: spreadsheet) == nil)
        // The restyle paints the header text white, so it fills the header too: white on white would not read.
        #expect(world.sheets.headerLook(title, in: spreadsheet) == FakeHeaderLook(fill: "#356854", text: "#FFFFFF", isBold: true))
    }

    @Test func groupSheetWhoseStylingWasRefusedStillGetsItsRowsAndDefenses() async throws {
        let world = try TestWorld()
        // Google refuses the style of every sheet the app adds: the sheets are made, plain.
        world.sheets.refusesStyling = true
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Bondar Oksana", "21-1"]], works: [["", "Lab 1", "Lab"]])
        let g1 = world.groupSheet("21-1")
        let session = world.session

        #expect(world.sheets.sheetStyle(g1, in: spreadsheet) == nil)
        #expect(world.sheets.rows(g1, in: spreadsheet).dropFirst(2).map { $0[1] } == ["Bondar Oksana", "Shevchenko Taras"])
        // Its rows were inserted, so the header got the app's cell formats again and reads without the banding.
        #expect(world.sheets.headerLook(g1, in: spreadsheet) == FakeHeaderLook(fill: "#356854", text: "#FFFFFF", isBold: true))
        let lab1 = try #require(session.works(subjectID: subject.id).first)
        let bondar = try #require(session.students(subjectID: subject.id).first { $0.fullName == "Bondar Oksana" })

        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: bondar.id, questions: [],
                                            grade: 8, note: "")
        await session.waitForPushes()

        #expect(world.sheets.cell(g1, "C3", in: spreadsheet).content == .number(8))
        #expect(session.syncError(subjectID: subject.id) == nil)
        #expect(!session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func addingALabKeepsTheStyle() async throws {
        let s = try await setUp()
        // Bondar Oksana's Lab 1 cell, coloured by hand.
        s.sheets.teacherSetBackground(.custom("green"), "C3", sheet: s.g1, in: s.spreadsheet)
        let restyled = s.sheets.restyles.count

        _ = try await s.session.addWork(subjectID: s.subject.id, name: "Lab 3", kind: .lab)
        await s.session.waitForPushes()

        #expect(s.grid(s.g1) == GridSize(rows: 4, columns: 6))
        #expect(s.style(s.g1) == expectedStyle(s.grid(s.g1)))
        #expect(s.sheets.restyles.dropFirst(restyled).filter { $0 == s.g1 }.count == 1)
        #expect(s.sheets.cell(s.g1, "C3", in: s.spreadsheet).background == .custom("green"))
    }

    @Test func newStudentRowIsStyled() async throws {
        let s = try await setUp()

        _ = try await s.session.addStudent(subjectID: s.subject.id, fullName: "Kozak Ivan", group: "21-1", subgroup: nil)
        await s.session.waitForPushes()

        #expect(s.grid(s.g1) == GridSize(rows: 5, columns: 5))
        #expect(s.style(s.g1) == expectedStyle(s.grid(s.g1)))
    }

    @Test func savingADefenseDoesNotRestyle() async throws {
        let s = try await setUp()
        let restyles = s.sheets.restyles
        let style = s.style(s.g1)

        _ = try await s.session.recordDefense(subjectID: s.subject.id, workID: try s.work("Lab 1").id,
                                              studentID: try s.student("Bondar Oksana").id, questions: [], grade: 8, note: "")
        await s.session.waitForPushes()

        #expect(s.sheets.restyles == restyles)
        #expect(s.style(s.g1) == style)
        // G1: Bondar (row 3); Lab 1 is column C. The changed cell's white background wins over the banding.
        #expect(s.sheets.cell(s.g1, "C3", in: s.spreadsheet).content == .number(8))
        #expect(s.sheets.cell(s.g1, "C3", in: s.spreadsheet).background == .white)
    }
}
