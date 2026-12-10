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

nonisolated enum GatewayError: Error, Equatable, Sendable {
    case offline
    case spreadsheetNotFound
    case sheetNotFound(String)
    case indexOutOfRange
    case notSignedIn
    case permissionDenied
    case rateLimited
    case temporarilyUnavailable
    /// Google refused the request as malformed; the message is Google's.
    case rejected(String)

    /// Worth trying again later without the teacher doing anything.
    var isRetryable: Bool {
        switch self {
        case .offline, .rateLimited, .temporarilyUnavailable: true
        case .spreadsheetNotFound, .sheetNotFound, .indexOutOfRange, .notSignedIn, .permissionDenied, .rejected: false
        }
    }
}

/// Requests the app can do without for now: those of a pull the app makes on its own. A gateway sends a request made
/// while `isDeferrable` is true only over a network that is not in Low Data Mode (not constrained); otherwise it
/// throws `DeferredInLowDataMode`, having sent nothing.
nonisolated enum DeferrableRequest {
    static let isDeferrable = TaskLocal(wrappedValue: false)
}

/// A deferrable request (`DeferrableRequest`) was not sent: the network is in Low Data Mode.
nonisolated struct DeferredInLowDataMode: Error, Equatable, Sendable {}

/// One change in a batch; rows and columns are 0-based and refer to the sheet as the earlier changes left it.
enum SheetChange: Equatable, Sendable {
    case insert(Dimension, at: Int, sheet: String)
    case delete(Dimension, at: Int, sheet: String)
    /// Array semantics: remove at `from`, insert at `to` (final position). Cells move with all their formatting.
    case move(Dimension, from: Int, to: Int, sheet: String)
    /// Overwrites cells 0..<values.count of `row`; notes, backgrounds and other cells untouched.
    case writeRow([CellContent], row: Int, sheet: String)
    /// `whiteBackground: false` leaves the background as it is.
    case writeCell(CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String)
    /// Applies a Group sheet's cell formats (`GroupSheetStyle`) again over its grid as the earlier changes left it:
    /// the font on every cell, the header row filled with the header colour and its text bold and white (readable
    /// with or without the banding), the borders. Backgrounds below the header row, values and notes stay; so do the
    /// banding, the filter and the frozen rows and columns.
    case restyle(sheet: String)
    /// Freezes the sheet's first `count` rows (0 unfreezes them). Sheets refuses it, and any later change of the
    /// batch, when every visible row would then be frozen.
    case freezeRows(Int, sheet: String)

    var sheet: String {
        switch self {
        case .insert(_, _, let sheet), .delete(_, _, let sheet), .move(_, _, _, let sheet),
             .writeRow(_, _, let sheet), .writeCell(_, _, _, _, _, let sheet), .restyle(let sheet),
             .freezeRows(_, let sheet):
            sheet
        }
    }
}

/// A sheet to create: its title, its rows of text, which rows and columns are hidden, which columns stay plain
/// text (so "21-1" is never read as a date), whether the sheet itself is hidden (listed only in the sheet list), and
/// whether it gets the Group sheet look (`GroupSheetStyle`). Sheets refuses a spreadsheet whose every sheet is hidden.
nonisolated struct NewSheet: Equatable, Sendable {
    var title: String
    var rows: [[String]]
    var hiddenRows: Set<Int>
    var hiddenColumns: Set<Int>
    var textColumns: Set<Int> = []
    var isHidden: Bool = false
    var isStyled: Bool = false
    /// Rows and columns frozen from the top and the left. Sheets refuses a sheet whose every visible row (or column)
    /// would be frozen.
    var frozenRows: Int = 0
    var frozenColumns: Int = 0
}

nonisolated struct SpreadsheetInfo: Equatable, Sendable {
    var title: String
    var sheetTitles: [String]
}

/// The teacher's Google spreadsheet as the app sees it. All rows and columns are 0-based.
protocol SubjectSpreadsheetGateway: AnyObject {
    /// One request: the spreadsheet with exactly `sheets`, each with a grid of exactly its rows and widest row; and
    /// one more that styles the styled ones (`NewSheet.isStyled`), when there are any.
    func createSpreadsheet(title: String, sheets: [NewSheet]) async throws -> SpreadsheetID
    func url(of spreadsheet: SpreadsheetID) -> URL
    func info(of spreadsheet: SpreadsheetID) async throws -> SpreadsheetInfo
    /// One request, all or none; grids sized as in `createSpreadsheet`. An empty list makes no request.
    func addSheets(_ sheets: [NewSheet], in spreadsheet: SpreadsheetID) async throws
    /// One request. Displayed text per sheet, in the order of `sheets`; trailing empty cells and rows trimmed.
    /// A formula shows its result (the fake, which does not evaluate, shows "").
    func readRows(sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[[String]]]
    /// Every cell's content per sheet, in the order of `sheets`, a formula as its formula; nil for a title the
    /// spreadsheet has no sheet of. One request when every sheet exists; an empty list makes no request.
    func readContents(sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[[CellContent]]?]
    /// One request. Displayed text of `column` from row 0 per sheet, in the order of `sheets`; trailing empty cells trimmed.
    func readColumn(_ column: Int, sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[String]]
    /// Applies `changes` in order as one request, all or none. An empty list makes no request.
    func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws
}
