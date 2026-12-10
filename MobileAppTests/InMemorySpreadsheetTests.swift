import Foundation
import Testing
@testable import MobileApp

@MainActor
struct InMemorySpreadsheetTests {
    private func spreadsheet() -> (sheets: InMemorySubjectSpreadsheet, id: SpreadsheetID) {
        let sheets = InMemorySubjectSpreadsheet()
        let id = sheets.makeSpreadsheet(title: "T")
        sheets.addTeacherSheet("S", rows: [["a"], ["b"]], in: id)
        return (sheets, id)
    }

    @Test func batchAppliesChangesInOrder() async throws {
        let (sheets, id) = spreadsheet()
        try await sheets.batchUpdate([
            .insert(.rows, at: 1, sheet: "S"),
            .writeRow([.text("x"), .number(2)], row: 1, sheet: "S"),
            .move(.rows, from: 2, to: 0, sheet: "S"),
            .writeCell(.text("n"), note: .set("note"), whiteBackground: true, row: 0, column: 1, sheet: "S"),
        ], in: id)
        #expect(sheets.rows("S", in: id) == [["b", "n"], ["a"], ["x", "2"]])
        #expect(sheets.cell("S", "B1", in: id).note == "note")
        #expect(sheets.cell("S", "B1", in: id).background == .white)
        #expect(sheets.writeBatches == [["S"]])
    }

    @Test func batchWithABadChangeAppliesNothing() async throws {
        let (sheets, id) = spreadsheet()
        await #expect(throws: GatewayError.indexOutOfRange) {
            try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .delete(.rows, at: 1000, sheet: "S")], in: id)
        }
        await #expect(throws: GatewayError.sheetNotFound("Missing")) {
            try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .writeRow([.text("y")], row: 0, sheet: "Missing")], in: id)
        }
        #expect(sheets.rows("S", in: id) == [["a"], ["b"]])
        #expect(sheets.writeBatchCount == 0)
    }

    @Test func failBeforeApplyingChangesNothing() async throws {
        let (sheets, id) = spreadsheet()
        sheets.failNextBatchBeforeApplying = true
        await #expect(throws: GatewayError.offline) { try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S")], in: id) }
        #expect(sheets.rows("S", in: id) == [["a"], ["b"]])
        #expect(sheets.writeBatchCount == 0)
        #expect(!sheets.failNextBatchBeforeApplying)
        try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S")], in: id)
        #expect(sheets.rows("S", in: id) == [["x"], ["b"]])
    }

    @Test func failAfterApplyingKeepsChanges() async throws {
        let (sheets, id) = spreadsheet()
        sheets.failNextBatchAfterApplying = true
        await #expect(throws: GatewayError.offline) { try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S")], in: id) }
        #expect(sheets.rows("S", in: id) == [["x"], ["b"]])
        #expect(sheets.writeBatchCount == 1)
        #expect(!sheets.failNextBatchAfterApplying)
    }

    @Test func oneBatchAcrossSheetsAndEmptyBatch() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("U", rows: [], in: id)
        try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .writeRow([.text("y")], row: 0, sheet: "U")], in: id)
        #expect(sheets.writeBatches == [["S", "U"]])
        sheets.isOffline = true
        try await sheets.batchUpdate([], in: id)
        #expect(sheets.writeBatchCount == 1)
    }

    @Test func readColumnReadsOneColumn() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("C", rows: [["ID", "x"], ["", "y"], [" a ", "z"], ["", "w"]], in: id)
        #expect(try await sheets.readColumn(0, sheets: ["C"], in: id) == [["ID", "", " a "]])
        #expect(sheets.reads == ["C"])
    }

    @Test func batchedReadIsOneRequestAndFailsOnTheFirstMissingSheet() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("C", rows: [["x"]], in: id)
        #expect(try await sheets.readRows(sheets: ["S", "C"], in: id) == [[["a"], ["b"]], [["x"]]])
        #expect(try await sheets.readColumn(0, sheets: ["C", "S"], in: id) == [["x"], ["a", "b"]])
        #expect(sheets.reads == ["S, C", "C, S"])
        await #expect(throws: GatewayError.sheetNotFound("Nope")) {
            try await sheets.readRows(sheets: ["S", "Nope", "Gone"], in: id)
        }
    }

    @Test func readContentsOfSeveralSheetsWithAMissingOne() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("Journal", rows: [["x"]], in: id)
        let before = sheets.reads.count

        let contents = try await sheets.readContents(sheets: ["S", "Gone", "Journal"], in: id)

        #expect(contents.count == 3)
        #expect(contents[0] == [[.text("a")], [.text("b")]])
        #expect(contents[1] == nil)
        #expect(contents[2] == [[.text("x")]])
        #expect(sheets.reads.count == before + 1)
        #expect(sheets.reads.last == "S, Gone, Journal")
    }

    @Test func createAndAddSheetsAreOneWriteBatchEach() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [
            NewSheet(title: "A", rows: [["h"]], hiddenRows: [], hiddenColumns: [0]),
            NewSheet(title: "B", rows: [], hiddenRows: [], hiddenColumns: []),
        ])
        try await sheets.addSheets([], in: id)
        try await sheets.addSheets([NewSheet(title: "C", rows: [["c"]], hiddenRows: [], hiddenColumns: [])], in: id)
        #expect(sheets.writeBatchCount == 2)
        #expect(try await sheets.info(of: id) == SpreadsheetInfo(title: "T", sheetTitles: ["A", "B", "C"]))
        #expect(sheets.isColumnHidden(0, sheet: "A", in: id))
        #expect(sheets.reads == [""])
    }

    @Test func textColumnsShiftWithColumnInsertsDeletesAndMoves() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [
            NewSheet(title: "A", rows: [["a", "b", "c", "d"]], hiddenRows: [], hiddenColumns: [], textColumns: [2]),
        ])
        func textColumns() -> [Int] { (0..<6).filter { sheets.isTextColumn($0, sheet: "A", in: id) } }
        #expect(textColumns() == [2])
        try await sheets.batchUpdate([.insert(.columns, at: 0, sheet: "A")], in: id)
        #expect(textColumns() == [3])
        try await sheets.batchUpdate([.move(.columns, from: 3, to: 1, sheet: "A")], in: id)
        #expect(textColumns() == [1])
        try await sheets.batchUpdate([.delete(.columns, at: 0, sheet: "A")], in: id)
        #expect(textColumns() == [0])
        try await sheets.batchUpdate([.delete(.columns, at: 0, sheet: "A")], in: id)
        #expect(textColumns() == [])
    }

    @Test func writingBelowTheGridIsRejectedUntilARowIsInserted() async throws {
        let (sheets, id) = spreadsheet()
        try await sheets.addSheets([NewSheet(title: "H", rows: [["h"]], hiddenRows: [], hiddenColumns: [])], in: id)
        await #expect(throws: GatewayError.indexOutOfRange) {
            try await sheets.batchUpdate([.writeRow([.text("x")], row: 1, sheet: "H")], in: id)
        }
        await #expect(throws: GatewayError.indexOutOfRange) {
            try await sheets.batchUpdate([.writeCell(.text("x"), note: .keep, whiteBackground: false, row: 0, column: 1, sheet: "H")], in: id)
        }
        try await sheets.batchUpdate([.insert(.rows, at: 1, sheet: "H"), .writeRow([.text("x")], row: 1, sheet: "H")], in: id)
        #expect(sheets.rows("H", in: id) == [["h"], ["x"]])
    }

    @Test func gridSizesFollowCreationTeacherEditsAndInsertsAndDeletes() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [
            NewSheet(title: "A", rows: [["a", "b", "c"], ["d"]], hiddenRows: [], hiddenColumns: []),
            NewSheet(title: "B", rows: [], hiddenRows: [], hiddenColumns: []),
        ])
        sheets.addTeacherSheet("T", rows: [["x"]], in: id)
        #expect(sheets.gridSize("A", in: id) == GridSize(rows: 2, columns: 3))
        #expect(sheets.gridSize("B", in: id) == GridSize(rows: 1, columns: 1))
        #expect(sheets.gridSize("T", in: id) == GridSize(rows: 1000, columns: 26))

        sheets.teacherAppendRow(["1", "2", "3", "4"], sheet: "A", in: id)
        #expect(sheets.gridSize("A", in: id) == GridSize(rows: 3, columns: 4))
        sheets.teacherSetCell(.text("z"), "B6", sheet: "A", in: id)
        #expect(sheets.gridSize("A", in: id) == GridSize(rows: 6, columns: 4))
        sheets.teacherSetRow(["q"], at: 7, sheet: "A", in: id)
        #expect(sheets.gridSize("A", in: id) == GridSize(rows: 8, columns: 4))

        sheets.teacherInsertRow(at: 0, sheet: "A", in: id)
        sheets.teacherInsertColumn(at: 4, sheet: "A", in: id)
        #expect(sheets.gridSize("A", in: id) == GridSize(rows: 9, columns: 5))
        sheets.teacherDeleteRow(at: 8, sheet: "A", in: id)
        sheets.teacherDeleteColumn(at: 0, sheet: "A", in: id)
        #expect(sheets.gridSize("A", in: id) == GridSize(rows: 8, columns: 4))
    }

    @Test func insertingAColumnShiftsFormulaReferencesAtOrAfterIt() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("F", rows: [], in: id)
        sheets.teacherSetCell(.formula("=IFERROR(AVERAGE(C3:D3),\"\")"), "E3", sheet: "F", in: id)

        sheets.teacherInsertColumn(at: 3, sheet: "F", in: id)
        #expect(sheets.cell("F", "F3", in: id).content == .formula("=IFERROR(AVERAGE(C3:E3),\"\")"))
        #expect(sheets.cell("F", "E3", in: id).content == .empty)

        sheets.teacherInsertColumn(at: 5, sheet: "F", in: id)
        #expect(sheets.cell("F", "G3", in: id).content == .formula("=IFERROR(AVERAGE(C3:E3),\"\")"))
    }

    @Test func deletingAColumnShiftsReferencesAfterItBack() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("F", rows: [], in: id)
        sheets.teacherSetCell(.formula("=IFERROR(AVERAGE(C3:E3),\"\")"), "F3", sheet: "F", in: id)

        sheets.teacherDeleteColumn(at: 3, sheet: "F", in: id)
        #expect(sheets.cell("F", "E3", in: id).content == .formula("=IFERROR(AVERAGE(C3:D3),\"\")"))

        sheets.teacherSetCell(.formula("=A1+$D$2+B7"), "G1", sheet: "F", in: id)
        sheets.teacherDeleteColumn(at: 3, sheet: "F", in: id)
        #expect(sheets.cell("F", "F1", in: id).content == .formula("=A1+#REF!+B7"))
    }

    @Test func insertingAndDeletingRowsShiftsRowNumbers() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("F", rows: [], in: id)
        sheets.teacherSetCell(.formula("=SUM($B2:C4)"), "E5", sheet: "F", in: id)

        sheets.teacherInsertRow(at: 2, sheet: "F", in: id)
        #expect(sheets.cell("F", "E6", in: id).content == .formula("=SUM($B2:C5)"))
        sheets.teacherDeleteRow(at: 0, sheet: "F", in: id)
        #expect(sheets.cell("F", "E5", in: id).content == .formula("=SUM($B1:C4)"))
    }

    // MARK: Ranges, other sheets, moves, and what Sheets refuses

    /// A sheet "F" holding `formula` in G1, in a spreadsheet that also has a sheet "Other".
    private func formulaSheet(_ formula: String) -> (sheets: InMemorySubjectSpreadsheet, id: SpreadsheetID) {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("F", rows: [], in: id)
        sheets.addTeacherSheet("Other", rows: [], in: id)
        sheets.teacherSetCell(.formula(formula), "G1", sheet: "F", in: id)
        return (sheets, id)
    }

    @Test func deletingTheLastColumnOfARangeShrinksIt() async throws {
        let (sheets, id) = formulaSheet("=SUM(C3:E3)")
        try await sheets.batchUpdate([.delete(.columns, at: 4, sheet: "F")], in: id)
        #expect(sheets.cell("F", "F1", in: id).content == .formula("=SUM(C3:D3)"))
    }

    @Test func deletingTheFirstColumnOfARangeShrinksIt() async throws {
        let (sheets, id) = formulaSheet("=SUM(C3:E3)")
        try await sheets.batchUpdate([.delete(.columns, at: 2, sheet: "F")], in: id)
        #expect(sheets.cell("F", "F1", in: id).content == .formula("=SUM(C3:D3)"))
    }

    @Test func deletingTheOnlyColumnOfARangeGivesRef() async throws {
        let (sheets, id) = formulaSheet("=SUM(C3:C3)")
        try await sheets.batchUpdate([.delete(.columns, at: 2, sheet: "F")], in: id)
        #expect(sheets.cell("F", "F1", in: id).content == .formula("=SUM(#REF!)"))
    }

    @Test func deletingARowOfARangeShrinksIt() async throws {
        let (sheets, id) = formulaSheet("=SUM(B2:B5)")
        try await sheets.batchUpdate([.delete(.rows, at: 3, sheet: "F")], in: id)
        #expect(sheets.cell("F", "G1", in: id).content == .formula("=SUM(B2:B4)"))
    }

    @Test func referencesToAnotherSheetAreLeftAlone() async throws {
        let (sheets, id) = formulaSheet("=SUM(Other!A1:B2)+B2")
        try await sheets.batchUpdate([.insert(.columns, at: 0, sheet: "F")], in: id)
        #expect(sheets.cell("F", "H1", in: id).content == .formula("=SUM(Other!A1:B2)+C2"))
    }

    @Test func movingAColumnMovesItsReferences() async throws {
        let (sheets, id) = formulaSheet("=D3+F3")
        try await sheets.batchUpdate([.move(.columns, from: 3, to: 6, sheet: "F")], in: id)
        #expect(sheets.cell("F", "F1", in: id).content == .formula("=G3+E3"))
    }

    @Test func movedRangeStaysInOrder() async throws {
        let (sheets, id) = formulaSheet("=SUM(D3:E3)")
        try await sheets.batchUpdate([.move(.columns, from: 4, to: 2, sheet: "F")], in: id)
        #expect(sheets.cell("F", "G1", in: id).content == .formula("=SUM(C3:E3)"))
    }

    @Test func movedRangeEndKeepsTheOtherAxis() async throws {
        let (sheets, id) = formulaSheet("=SUM(D3:E5)")
        try await sheets.batchUpdate([.move(.columns, from: 4, to: 2, sheet: "F")], in: id)
        #expect(sheets.cell("F", "G1", in: id).content == .formula("=SUM(C3:E5)"))
    }

    @Test func referenceBeforeAColonIsNotRewrittenAlone() async throws {
        let (sheets, id) = formulaSheet("=SUM(C3:LOG10(2))")
        try await sheets.batchUpdate([.insert(.columns, at: 0, sheet: "F")], in: id)
        #expect(sheets.cell("F", "H1", in: id).content == .formula("=SUM(C3:LOG10(2))"))
    }

    @Test func absoluteRangeFollowsAnInsert() async throws {
        let (sheets, id) = formulaSheet("=SUM($C$3:$E$3)")
        try await sheets.batchUpdate([.insert(.columns, at: 0, sheet: "F")], in: id)
        #expect(sheets.cell("F", "H1", in: id).content == .formula("=SUM($D$3:$F$3)"))
    }

    @Test func deletingAnInnerColumnShortensARange() async throws {
        let (sheets, id) = formulaSheet("=SUM(C3:E3)")
        try await sheets.batchUpdate([.delete(.columns, at: 3, sheet: "F")], in: id)
        #expect(sheets.cell("F", "F1", in: id).content == .formula("=SUM(C3:D3)"))
    }

    @Test func movingARowMovesARangeOnIt() async throws {
        let (sheets, id) = formulaSheet("=SUM(C3:E3)")
        try await sheets.batchUpdate([.move(.rows, from: 2, to: 5, sheet: "F")], in: id)
        #expect(sheets.cell("F", "G1", in: id).content == .formula("=SUM(C6:E6)"))
    }

    @Test func deletingEveryRowIsRejected() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [NewSheet(title: "S", rows: [["a"]], hiddenRows: [], hiddenColumns: [])])
        await #expect(throws: GatewayError.rejected("You can't delete all the rows on the sheet.")) {
            try await sheets.batchUpdate([.delete(.rows, at: 0, sheet: "S")], in: id)
        }
        #expect(sheets.rows("S", in: id) == [["a"]])
        #expect(sheets.gridSize("S", in: id) == GridSize(rows: 1, columns: 1))
        #expect(sheets.writeBatchCount == 1)  // only the creation
    }

    @Test func deletingEveryColumnIsRejected() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [NewSheet(title: "S", rows: [["a"]], hiddenRows: [], hiddenColumns: [])])
        await #expect(throws: GatewayError.rejected("You can't delete all the columns on the sheet.")) {
            try await sheets.batchUpdate([.delete(.columns, at: 0, sheet: "S")], in: id)
        }
        #expect(sheets.rows("S", in: id) == [["a"]])
        #expect(sheets.gridSize("S", in: id) == GridSize(rows: 1, columns: 1))
    }

    @Test func addingASheetWhoseTitleExistsIsRejected() async throws {
        let (sheets, id) = spreadsheet()
        let writes = sheets.writeBatchCount
        let duplicate = NewSheet(title: "S", rows: [], hiddenRows: [], hiddenColumns: [])
        let other = NewSheet(title: "N", rows: [], hiddenRows: [], hiddenColumns: [])
        let message = "A sheet with the name \"S\" already exists. Please enter another name."
        await #expect(throws: GatewayError.rejected(message)) { try await sheets.addSheets([other, duplicate], in: id) }
        await #expect(throws: GatewayError.rejected(message)) {
            _ = try await sheets.createSpreadsheet(title: "X", sheets: [duplicate, duplicate])
        }
        #expect(sheets.sheetTitles(of: id) == ["S"])
        #expect(sheets.spreadsheetTitles == ["T"])
        #expect(sheets.writeBatchCount == writes)
    }

    @Test func addingASheetWhoseTitleDiffersOnlyInCaseIsRejected() async throws {
        let (sheets, id) = spreadsheet()
        sheets.addTeacherSheet("Journal", rows: [], in: id)
        let titles = sheets.sheetTitles(of: id)
        let lower = NewSheet(title: "journal", rows: [], hiddenRows: [], hiddenColumns: [])
        await #expect(throws: GatewayError.rejected("A sheet with the name \"journal\" already exists. Please enter another name.")) {
            try await sheets.addSheets([lower], in: id)
        }
        #expect(sheets.sheetTitles(of: id) == titles)
    }

    @Test func spreadsheetWithEverySheetHiddenIsRefused() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let message = "You can't hide all the sheets in a document."
        let hidden = NewSheet(title: "H", rows: [["h"]], hiddenRows: [], hiddenColumns: [], isHidden: true)
        let shown = NewSheet(title: "V", rows: [["v"]], hiddenRows: [], hiddenColumns: [])

        await #expect(throws: GatewayError.rejected(message)) {
            _ = try await sheets.createSpreadsheet(title: "All hidden", sheets: [hidden])
        }
        #expect(sheets.spreadsheetTitles == [])
        #expect(sheets.writeBatchCount == 0)

        let id = try await sheets.createSpreadsheet(title: "T", sheets: [shown, hidden])
        #expect(sheets.isSheetHidden("H", in: id))
        #expect(!sheets.isSheetHidden("V", in: id))

        let empty = sheets.makeSpreadsheet(title: "Empty")
        await #expect(throws: GatewayError.rejected(message)) { try await sheets.addSheets([hidden], in: empty) }
        #expect(sheets.sheetTitles(of: empty) == [])

        let other = NewSheet(title: "H2", rows: [], hiddenRows: [], hiddenColumns: [], isHidden: true)
        try await sheets.addSheets([other], in: id)
        #expect(sheets.isSheetHidden("H2", in: id))
        #expect(sheets.writeBatchCount == 2)
    }

    @Test func freezingEveryVisibleRowOrColumnIsRefused() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let rowsMessage = "You can't freeze all visible rows on the sheet."
        let columnsMessage = "You can't freeze all visible columns on the sheet."
        // Row 1 is hidden, so freezing two rows freezes every visible one.
        let frozenRows = NewSheet(title: "R", rows: [["ID", "x"], ["", "Name"]], hiddenRows: [0], hiddenColumns: [], frozenRows: 2)
        let frozenColumns = NewSheet(title: "C", rows: [["ID", "Name"]], hiddenRows: [], hiddenColumns: [0], frozenColumns: 2)

        await #expect(throws: GatewayError.rejected(rowsMessage)) { _ = try await sheets.createSpreadsheet(title: "T", sheets: [frozenRows]) }
        await #expect(throws: GatewayError.rejected(columnsMessage)) { _ = try await sheets.createSpreadsheet(title: "T", sheets: [frozenColumns]) }
        #expect(sheets.spreadsheetTitles == [])

        // A Group sheet is created with its columns frozen; its rows can be frozen once a row below them shows.
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [GroupSheetLayout.newSheet(title: "G")])
        #expect(sheets.sheetStyle("G", in: id)?.frozenRows == 0)
        #expect(sheets.sheetStyle("G", in: id)?.frozenColumns == 2)
        await #expect(throws: GatewayError.rejected(rowsMessage)) { try await sheets.batchUpdate([.freezeRows(2, sheet: "G")], in: id) }
        try await sheets.batchUpdate([.insert(.rows, at: 2, sheet: "G"), .freezeRows(2, sheet: "G")], in: id)
        #expect(sheets.sheetStyle("G", in: id)?.frozenRows == 2)
        #expect(sheets.rowFreezes == ["G"])

        // Deleting the last row below the frozen ones is refused too, unless the rows are unfrozen first.
        await #expect(throws: GatewayError.rejected(rowsMessage)) { try await sheets.batchUpdate([.delete(.rows, at: 2, sheet: "G")], in: id) }
        try await sheets.batchUpdate([.freezeRows(0, sheet: "G"), .delete(.rows, at: 2, sheet: "G")], in: id)
        #expect(sheets.gridSize("G", in: id) == GridSize(rows: 2, columns: 3))
        #expect(sheets.sheetStyle("G", in: id)?.frozenRows == 0)
        #expect(sheets.rowFreezes == ["G", "G"])
    }

    @Test func restyleCoversTheCurrentGrid() async throws {
        let sheets = InMemorySubjectSpreadsheet()
        let id = try await sheets.createSpreadsheet(title: "T", sheets: [
            GroupSheetLayout.newSheet(title: "G"), NewSheet(title: "Plain", rows: [["a"]], hiddenRows: [], hiddenColumns: []),
        ])
        let created = try #require(sheets.sheetStyle("G", in: id))
        #expect(created.formattedGrid == GridSize(rows: 2, columns: 3))
        #expect(sheets.sheetStyle("Plain", in: id) == nil)

        try await sheets.batchUpdate([
            .insert(.rows, at: 2, sheet: "G"),
            .insert(.columns, at: 3, sheet: "G"),
            .restyle(sheet: "G"),
            .insert(.rows, at: 3, sheet: "G"),
        ], in: id)

        // The cell formats cover the grid as the batch held it at the restyle; inserts do not move them.
        var restyled = created
        restyled.formattedGrid = GridSize(rows: 3, columns: 4)
        #expect(sheets.sheetStyle("G", in: id) == restyled)
        #expect(sheets.gridSize("G", in: id) == GridSize(rows: 4, columns: 4))
        #expect(sheets.restyles == ["G"])

        // All or none: a batch that fails records no restyle.
        await #expect(throws: GatewayError.indexOutOfRange) {
            try await sheets.batchUpdate([.restyle(sheet: "G"), .delete(.rows, at: 99, sheet: "G")], in: id)
        }
        #expect(sheets.restyles == ["G"])
        #expect(sheets.sheetStyle("G", in: id) == restyled)
    }
}
