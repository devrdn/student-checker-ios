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
}
