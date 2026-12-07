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

enum Dimension: Sendable {
    case rows
    case columns
}

enum GatewayError: Error, Equatable {
    case offline
    case spreadsheetNotFound
    case sheetNotFound(String)
    case indexOutOfRange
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
    func appendRow(_ values: [CellContent], sheet: String, in spreadsheet: SpreadsheetID) async throws
    /// Overwrites cells 0..<values.count of `row`; notes, backgrounds and other cells untouched.
    func updateRow(_ values: [CellContent], at row: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    func insert(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    func delete(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    /// Array semantics: remove at `from`, insert at `to` (final position). Cells move with all their formatting.
    func move(_ dimension: Dimension, from: Int, to: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
    func writeCell(_ content: CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws
}
