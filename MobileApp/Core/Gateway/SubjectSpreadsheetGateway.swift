import Foundation

nonisolated struct SpreadsheetID: Hashable, Codable, Sendable {
    var rawValue: String
}

enum CellContent: Equatable, Codable, Sendable {
    case empty
    case text(String)
    case number(Double)
    case formula(String)
}

extension CellContent {
    /// What the sheet shows for the cell; a formula's result is not known here, so it shows as "".
    var displayedText: String {
        switch self {
        case .empty, .formula: ""
        case .text(let text): text
        case .number(let number):
            number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        }
    }
}

enum NoteUpdate: Equatable, Sendable {
    case keep
    case set(String)
    case clear
}

enum Dimension: Equatable, Sendable {
    case rows
    case columns
}

enum GatewayError: Error, Equatable {
    case offline
    case spreadsheetNotFound
    case sheetNotFound(String)
    case indexOutOfRange
}

/// One change in a batch; rows and columns are 0-based and refer to the sheet as the earlier changes left it.
enum SheetChange: Equatable, Sendable {
    case insert(Dimension, at: Int, sheet: String)
    case delete(Dimension, at: Int, sheet: String)
    /// Array semantics, like the old `move`.
    case move(Dimension, from: Int, to: Int, sheet: String)
    /// Overwrites cells 0..<values.count of `row`; notes, backgrounds and other cells untouched.
    case writeRow([CellContent], row: Int, sheet: String)
    /// `whiteBackground: false` leaves the background as it is.
    case writeCell(CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String)

    var sheet: String {
        switch self {
        case .insert(_, _, let sheet), .delete(_, _, let sheet), .move(_, _, _, let sheet),
             .writeRow(_, _, let sheet), .writeCell(_, _, _, _, _, let sheet):
            sheet
        }
    }
}

/// The teacher's Google spreadsheet as the app sees it. All rows and columns are 0-based.
protocol SubjectSpreadsheetGateway: AnyObject {
    func createSpreadsheet(title: String) async throws -> SpreadsheetID
    func url(of spreadsheet: SpreadsheetID) -> URL
    func sheetTitles(in spreadsheet: SpreadsheetID) async throws -> [String]
    func addSheet(title: String, rows: [[String]], hiddenRows: Set<Int>, hiddenColumns: Set<Int>, in spreadsheet: SpreadsheetID) async throws
    /// Displayed text of every row; trailing empty cells and trailing empty rows trimmed. Formula cells read as "".
    func readRows(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[String]]
    /// Like `readRows`, in one request, but every cell's content: a formula reads as the formula, not its result.
    func readContents(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[CellContent]]
    /// Displayed text of one column from row 0, trailing empty cells trimmed; one request.
    func readColumn(_ column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws -> [String]
    /// Applies `changes` in order as one request, all or none. An empty list makes no request.
    func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws
    func appendRow(_ values: [CellContent], sheet: String, in spreadsheet: SpreadsheetID) async throws
    /// Overwrites cells 0..<values.count of `row`; notes, backgrounds and other cells untouched.
    func updateRow(_ values: [CellContent], at row: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    func insert(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    func delete(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    /// Array semantics: remove at `from`, insert at `to` (final position). Cells move with all their formatting.
    func move(_ dimension: Dimension, from: Int, to: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    func writeCell(_ content: CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
}
