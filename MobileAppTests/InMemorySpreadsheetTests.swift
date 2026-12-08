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
            try await sheets.batchUpdate([.writeRow([.text("x")], row: 0, sheet: "S"), .delete(.rows, at: 5, sheet: "S")], in: id)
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
}
