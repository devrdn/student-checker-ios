import Foundation

enum CellBackground: Equatable {
    case none
    case white
    case custom(String)
}

/// One cell as Google Sheets keeps it: content plus everything that travels with the cell when rows or columns move.
struct FakeCell: Equatable {
    var content: CellContent = .empty
    var note: String?
    var background: CellBackground = .none
    var otherFormatting: String?

    var displayedText: String { content.displayedText }
}

/// The size of a sheet's grid: the cells that exist, empty or not.
struct GridSize: Equatable {
    var rows: Int
    var columns: Int
}

/// The look of a sheet the app created styled (`GroupSheetStyle`), as Sheets would show it: header fill (the
/// banding's header colour), header text colour and weight, font, band colours, the row the basic filter starts on,
/// the frozen rows and columns, and the grid the cell formats (font, header text, borders) last covered. Rows and
/// columns inserted since are outside `formattedGrid` until a `.restyle`; banding and filter are open-ended, so they
/// cover them anyway.
struct FakeSheetStyle: Equatable {
    var headerFill: String, headerText: String, isHeaderBold: Bool, fontFamily: String, bandColors: [String]
    var filterFromRow: Int, frozenRows: Int, frozenColumns: Int
    /// The grid the cell formats last covered.
    var formattedGrid: GridSize
}

/// The header row (row 2) as the teacher sees it, for any sheet: its fill, which is the cells' own fill, else the
/// banding's header colour, else none; its text colour (nil for the default); and whether its text is bold.
struct FakeHeaderLook: Equatable {
    var fill: String?
    var text: String?
    var isBold: Bool
}

/// The header row's cell formats, as the app's style requests leave them: kept apart from the banding, which a sheet
/// may lack (its styling refused, or a sheet the app did not style).
private struct HeaderCellFormat: Equatable {
    var fill: String?
    var text: String
    var isBold: Bool

    /// What the app's cell formats (`GroupSheetStyle`) set on the header row.
    static let app = HeaderCellFormat(fill: GroupSheetStyle.headerFill, text: GroupSheetStyle.headerText, isBold: true)
}

/// A sheet's cells inside a grid of `rowCount` × `columnCount`. Rows may be ragged and `cells` may be shorter than the
/// grid; a missing cell is an empty cell. Hidden flags move with their row or column.
private struct FakeSheet {
    var title: String
    var cells: [[FakeCell]] = []
    var rowCount = 1
    var columnCount = 1
    var hiddenRows: Set<Int> = []
    var hiddenColumns: Set<Int> = []
    /// Columns that hold plain text: they shift with the columns like the hidden flags.
    var textColumns: Set<Int> = []
    /// Listed only in the sheet list.
    var isHidden = false
    /// nil for a sheet created without the Group sheet look, or made by the teacher. Its frozen counts are those of
    /// the sheet (`frozenRows`, `frozenColumns`), filled in by `InMemorySubjectSpreadsheet.sheetStyle(_:in:)`.
    var style: FakeSheetStyle?
    /// Rows and columns frozen from the top and the left; they stay where they are when rows or columns change.
    var frozenRows = 0
    var frozenColumns = 0
    /// Set by a styled sheet's creation and by every `.restyle`; nil for a sheet the app never formatted.
    var headerFormat: HeaderCellFormat?

    var gridSize: GridSize { GridSize(rows: rowCount, columns: columnCount) }

    /// What Sheets answers when every visible row, or every visible column, would be frozen; nil otherwise. Sheets
    /// refuses the request that would get there: a sheet created or a freeze set so, and (its wording not checked) a
    /// row or column deleted or hidden so.
    var freezeError: GatewayError? {
        func allFrozen(_ frozen: Int, _ count: Int, _ hidden: Set<Int>) -> Bool {
            frozen > 0 && !(frozen..<max(frozen, count)).contains { !hidden.contains($0) }
        }
        if allFrozen(frozenRows, rowCount, hiddenRows) { return .rejected("You can't freeze all visible rows on the sheet.") }
        if allFrozen(frozenColumns, columnCount, hiddenColumns) {
            return .rejected("You can't freeze all visible columns on the sheet.")
        }
        return nil
    }

    /// What the app's style requests (`GroupSheetStyle`) leave on the sheet: the banding, the filter and the cell
    /// formats over the grid as it is now.
    mutating func takeAppStyle() {
        style = FakeSheetStyle(
            headerFill: GroupSheetStyle.headerFill, headerText: GroupSheetStyle.headerText, isHeaderBold: true,
            fontFamily: GroupSheetStyle.fontFamily, bandColors: GroupSheetStyle.bandColors,
            filterFromRow: GroupSheetStyle.headerRow, frozenRows: frozenRows, frozenColumns: frozenColumns,
            formattedGrid: gridSize)
        headerFormat = .app
    }

    func cell(row: Int, column: Int) -> FakeCell {
        guard row >= 0, column >= 0, row < cells.count, column < cells[row].count else { return FakeCell() }
        return cells[row][column]
    }

    /// Edits a cell, growing the grid to hold it: what the teacher typing below or right of the grid does in Sheets.
    mutating func modifyCell(row: Int, column: Int, _ change: (inout FakeCell) -> Void) {
        rowCount = max(rowCount, row + 1)
        columnCount = max(columnCount, column + 1)
        while cells.count <= row { cells.append([]) }
        while cells[row].count <= column { cells[row].append(FakeCell()) }
        change(&cells[row][column])
    }

    mutating func setRow(_ values: [CellContent], at row: Int) {
        for (column, content) in values.enumerated() {
            modifyCell(row: row, column: column) { $0.content = content }
        }
    }

    mutating func writeRow(_ values: [CellContent], at row: Int) throws {
        guard (0..<rowCount).contains(row), values.count <= columnCount else { throw GatewayError.indexOutOfRange }
        setRow(values, at: row)
    }

    mutating func writeCell(_ content: CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int) throws {
        guard (0..<rowCount).contains(row), (0..<columnCount).contains(column) else { throw GatewayError.indexOutOfRange }
        modifyCell(row: row, column: column) { cell in
            cell.content = content
            switch note {
            case .keep: break
            case .set(let text): cell.note = text
            case .clear: cell.note = nil
            }
            if whiteBackground { cell.background = .white }
        }
    }

    mutating func apply(_ change: SheetChange) throws {
        switch change {
        case .insert(let dimension, let index, _): try insert(dimension, at: index)
        case .delete(let dimension, let index, _): try delete(dimension, at: index)
        case .move(let dimension, let from, let to, _): try move(dimension, from: from, to: to)
        case .writeRow(let values, let row, _): try writeRow(values, at: row)
        case .writeCell(let content, let note, let whiteBackground, let row, let column, _):
            try writeCell(content, note: note, whiteBackground: whiteBackground, row: row, column: column)
        case .restyle:
            // Sheets applies the cell formats to any sheet; only a styled sheet has a record of what they cover.
            let grid = gridSize
            style?.formattedGrid = grid
            headerFormat = .app
        case .freezeRows(let count, _):
            frozenRows = count
        }
    }

    func displayedColumn(_ column: Int) -> [String] {
        var texts = cells.indices.map { cell(row: $0, column: column).displayedText }
        while texts.last == "" { texts.removeLast() }
        return texts
    }

    var displayedRows: [[String]] {
        Self.trimmed(cells.map { $0.map(\.displayedText) }, empty: "")
    }

    var contentRows: [[CellContent]] {
        Self.trimmed(cells.map { $0.map(\.content) }, empty: .empty)
    }

    /// Without trailing empty cells and trailing empty rows.
    private static func trimmed<Value: Equatable>(_ rows: [[Value]], empty: Value) -> [[Value]] {
        var rows = rows.map { row in
            var row = row
            while row.last == empty { row.removeLast() }
            return row
        }
        while rows.last?.isEmpty == true { rows.removeLast() }
        return rows
    }

    var firstRowAfterContent: Int {
        (cells.lastIndex { row in row.contains { $0.content != .empty } }).map { $0 + 1 } ?? 0
    }

    mutating func insert(_ dimension: Dimension, at index: Int) throws {
        switch dimension {
        case .rows:
            guard (0...rowCount).contains(index) else { throw GatewayError.indexOutOfRange }
            while cells.count < index { cells.append([]) }
            cells.insert([], at: index)
            rowCount += 1
            hiddenRows = Set(hiddenRows.map { $0 >= index ? $0 + 1 : $0 })
        case .columns:
            guard (0...columnCount).contains(index) else { throw GatewayError.indexOutOfRange }
            for row in cells.indices where cells[row].count > index {
                cells[row].insert(FakeCell(), at: index)
            }
            columnCount += 1
            hiddenColumns = Set(hiddenColumns.map { $0 >= index ? $0 + 1 : $0 })
            textColumns = Set(textColumns.map { $0 >= index ? $0 + 1 : $0 })
        }
        followReferences(dimension, .insert(at: index))
    }

    mutating func delete(_ dimension: Dimension, at index: Int) throws {
        switch dimension {
        case .rows:
            guard (0..<rowCount).contains(index) else { throw GatewayError.indexOutOfRange }
            guard rowCount > 1 else { throw GatewayError.rejected("You can't delete all the rows on the sheet.") }
            if index < cells.count { cells.remove(at: index) }
            rowCount -= 1
            hiddenRows = Set(hiddenRows.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
        case .columns:
            guard (0..<columnCount).contains(index) else { throw GatewayError.indexOutOfRange }
            guard columnCount > 1 else { throw GatewayError.rejected("You can't delete all the columns on the sheet.") }
            for row in cells.indices where cells[row].count > index {
                cells[row].remove(at: index)
            }
            columnCount -= 1
            hiddenColumns = Set(hiddenColumns.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
            textColumns = Set(textColumns.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
        }
        followReferences(dimension, .delete(at: index))
    }

    mutating func move(_ dimension: Dimension, from: Int, to: Int) throws {
        switch dimension {
        case .rows:
            guard (0..<rowCount).contains(from), (0..<rowCount).contains(to) else { throw GatewayError.indexOutOfRange }
            while cells.count < rowCount { cells.append([]) }
            cells.insert(cells.remove(at: from), at: to)
            hiddenRows = Self.moved(hiddenRows, count: rowCount, from: from, to: to)
        case .columns:
            guard (0..<columnCount).contains(from), (0..<columnCount).contains(to) else { throw GatewayError.indexOutOfRange }
            for row in cells.indices {
                while cells[row].count < columnCount { cells[row].append(FakeCell()) }
                cells[row].insert(cells[row].remove(at: from), at: to)
            }
            hiddenColumns = Self.moved(hiddenColumns, count: columnCount, from: from, to: to)
            textColumns = Self.moved(textColumns, count: columnCount, from: from, to: to)
        }
        followReferences(dimension, .move(from: from, to: to))
    }

    /// Rewrites the A1 references of every formula in the sheet, as Sheets does when rows or columns change.
    private mutating func followReferences(_ dimension: Dimension, _ edit: FormulaReference.Edit) {
        for row in cells.indices {
            for column in cells[row].indices {
                if case .formula(let formula) = cells[row][column].content {
                    cells[row][column].content = .formula(FormulaReference.rewritten(formula, dimension, edit))
                }
            }
        }
    }

    private static func moved(_ hidden: Set<Int>, count: Int, from: Int, to: Int) -> Set<Int> {
        var flags = (0..<count).map { hidden.contains($0) }
        flags.insert(flags.remove(at: from), at: to)
        return Set(flags.indices.filter { flags[$0] })
    }
}

/// The A1 references and ranges in a formula (`C3`, `C3:E3`, `$C$3`), which is all the app writes. A range is one unit.
/// Text in quotes, function names such as `LOG10(` and references to other sheets (`Sheet!A1`, `Sheet!A1:B2`, both
/// ends) are left alone.
private enum FormulaReference {
    enum Edit {
        case insert(at: Int)
        /// A single reference to the deleted row or column becomes `#REF!`. A range loses it: a deleted start or end
        /// moves inward, and a range whose every row or column is deleted becomes `#REF!`.
        case delete(at: Int)
        /// A column or row's references follow it to where it lands: what Sheets does, which a delete followed by an
        /// insert would turn into `#REF!`. Each end of a range follows its own column or row.
        case move(from: Int, to: Int)

        func apply(to index: Int) -> Int? {
            switch self {
            case .insert(let at): return index >= at ? index + 1 : index
            case .delete(let at): return index == at ? nil : (index > at ? index - 1 : index)
            case .move(let from, let to):
                if index == from { return to }
                if from < to, index > from, index <= to { return index - 1 }
                if from > to, index >= to, index < from { return index + 1 }
                return index
            }
        }

        /// The new indexes of a range's start and end, or nil when nothing of the range is left.
        ///
        /// Not verified against Google Sheets (see `docs/manual-checks/google-sheets.md`): a range that loses one
        /// column stays `C3:C3` here, and the ends of a moved range follow their own column or row, which may differ
        /// from Sheets' remove-and-insert rule at the range edges.
        func apply(toRange start: Int, _ end: Int) -> (start: Int, end: Int)? {
            if case .delete(let at) = self {
                let (first, last) = (min(start, end), max(start, end))
                if at < first { return (start - 1, end - 1) }
                if at > last { return (start, end) }
                if first == last { return nil }
                // The deleted end moves inward; a deleted inner row or column shortens the range by one.
                return start <= end ? (start, end - 1) : (start - 1, end)
            }
            guard let newStart = apply(to: start), let newEnd = apply(to: end) else { return nil }
            return (newStart, newEnd)
        }
    }

    /// One end of a reference: `$C$3` is ("$", "C", "$", 3).
    private struct Cell {
        var columnMark: String, letters: String, rowMark: String, digits: Int

        func index(_ dimension: Dimension) -> Int {
            dimension == .columns ? FormulaReference.columnIndex(letters) : digits - 1
        }

        func moved(to index: Int, _ dimension: Dimension) -> Cell {
            var cell = self
            if dimension == .columns { cell.letters = FormulaReference.columnLetters(index) } else { cell.digits = index + 1 }
            return cell
        }

        var text: String { "\(columnMark)\(letters)\(rowMark)\(digits)" }
    }

    private static let pattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_.!$:])(\$?)([A-Z]{1,3})(\$?)([0-9]+)(?::(\$?)([A-Z]{1,3})(\$?)([0-9]+))?(?![A-Za-z0-9_(:])"#
    )

    static func rewritten(_ formula: String, _ dimension: Dimension, _ edit: Edit) -> String {
        // Odd-numbered pieces between double quotes are text.
        let pieces = formula.components(separatedBy: "\"")
        return pieces.enumerated().map { number, piece in
            number % 2 == 1 ? piece : rewrittenReferences(piece, dimension, edit)
        }.joined(separator: "\"")
    }

    private static func rewrittenReferences(_ code: String, _ dimension: Dimension, _ edit: Edit) -> String {
        var result = code
        let whole = NSRange(code.startIndex..., in: code)
        for match in pattern.matches(in: code, range: whole).reversed() {
            func part(_ group: Int) -> String { String(code[Range(match.range(at: group), in: code)!]) }
            func cell(from group: Int) -> Cell {
                Cell(columnMark: part(group), letters: part(group + 1), rowMark: part(group + 2), digits: Int(part(group + 3))!)
            }
            let start = cell(from: 1)
            let replacement: String
            if match.range(at: 5).location == NSNotFound {
                if let new = edit.apply(to: start.index(dimension)) {
                    replacement = start.moved(to: new, dimension).text
                } else {
                    replacement = "#REF!"
                }
            } else {
                let end = cell(from: 5)
                if let new = edit.apply(toRange: start.index(dimension), end.index(dimension)) {
                    var ends = [start.moved(to: new.start, dimension), end.moved(to: new.end, dimension)]
                    // A moved end can land before the other; the range is put back in order by swapping only the
                    // edited axis's components (with their `$`), the other axis stays as written. Sheets' exact
                    // treatment of a moved range end is not verified.
                    if new.start > new.end { ends = Self.swappedAxis(ends[0], ends[1], dimension) }
                    replacement = "\(ends[0].text):\(ends[1].text)"
                } else {
                    replacement = "#REF!"
                }
            }
            result.replaceSubrange(Range(match.range, in: result)!, with: replacement)
        }
        return result
    }

    private static func swappedAxis(_ first: Cell, _ second: Cell, _ dimension: Dimension) -> [Cell] {
        var (a, b) = (first, second)
        if dimension == .columns {
            (a.columnMark, a.letters, b.columnMark, b.letters) = (b.columnMark, b.letters, a.columnMark, a.letters)
        } else {
            (a.rowMark, a.digits, b.rowMark, b.digits) = (b.rowMark, b.digits, a.rowMark, a.digits)
        }
        return [a, b]
    }

    private static func columnIndex(_ letters: String) -> Int {
        letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value - 64) } - 1
    }

    private static func columnLetters(_ index: Int) -> String {
        var letters = "", rest = index + 1
        while rest > 0 {
            letters = String(UnicodeScalar(UInt8(65 + (rest - 1) % 26))) + letters
            rest = (rest - 1) / 26
        }
        return letters
    }
}

private struct FakeSpreadsheet {
    let id: SpreadsheetID
    var title: String
    var sheets: [FakeSheet] = []
}

/// A spreadsheet in memory that behaves like Google Sheets for everything the app relies on.
/// Gateway methods are what the app calls; the `teacher…` helpers act as the teacher editing the sheet by hand.
final class InMemorySubjectSpreadsheet: SubjectSpreadsheetGateway {
    /// Every gateway call throws `.offline`.
    var isOffline = false
    /// Google refuses the request that styles sheets added by `addSheets`, as it might refuse an open-ended banding:
    /// the sheets stay added, plain but usable, and the call succeeds (the adapter swallows the refusal).
    var refusesStyling = false
    /// The phone's network is in Low Data Mode: a deferrable request (`DeferrableRequest`) throws
    /// `DeferredInLowDataMode` before it applies or reads anything; the others answer as usual.
    var isInLowDataMode = false
    /// The next mutating request throws `.offline` without applying anything, then resets.
    var failNextBatchBeforeApplying = false
    /// The next mutating request applies, then throws `.offline` and resets (a lost response).
    var failNextBatchAfterApplying = false
    /// Thrown by the next gateway call of any kind, reads included, before it applies or reads anything; then reset.
    private var nextRequestError: GatewayError?
    /// Every gateway call on a spreadsheet listed here throws its error before it applies or reads anything; the
    /// other spreadsheets answer as usual.
    var requestErrors: [SpreadsheetID: GatewayError] = [:]
    /// Every gateway call on a spreadsheet listed here throws `CancellationError` before it applies or reads anything,
    /// though the calling task is not cancelled (a stray cancellation, such as a `URLError.cancelled` of its own).
    var cancelsRequests: Set<SpreadsheetID> = []
    /// When set, a request of a cancelled task throws this instead of `CancellationError` (a request that fails in
    /// another way once its task is cancelled).
    var failsCancelledRequestsWith: GatewayError?
    /// One entry per reading request, in order: the titles of the sheets it read joined with ", " (`""` for `info`).
    private(set) var reads: [String] = []
    /// For each mutating request that applied, the titles of the sheets it changed.
    private(set) var writeBatches: [Set<String>] = []
    /// The title of the sheet of each `.restyle` applied, in order.
    private(set) var restyles: [String] = []
    /// The title of the sheet of each `.freezeRows` applied, in order.
    private(set) var rowFreezes: [String] = []
    var readCount: Int { reads.count }
    var writeBatchCount: Int { writeBatches.count }
    /// The next reading request parks before it connects (`parkNextRead()`).
    private var parksNextRead = false
    /// The parked read, until `resumeParkedRead()`.
    private var parkedRead: CheckedContinuation<Void, Never>?
    /// Callers of `waitUntilReadIsParked()` waiting for a read to park.
    private var parkWatchers: [CheckedContinuation<Void, Never>] = []

    private var spreadsheets: [FakeSpreadsheet] = []
    private var nextNumber = 1

    // MARK: Gateway

    func createSpreadsheet(title: String, sheets: [NewSheet]) async throws -> SpreadsheetID {
        var id: SpreadsheetID?
        try await write(in: nil) {
            // Refused before the spreadsheet exists, so a refused creation leaves nothing behind. Without sheets,
            // Sheets adds a visible one of its own.
            if let error = Self.duplicateTitleError(in: sheets.map(\.title)) { throw error }
            if !sheets.isEmpty, sheets.allSatisfy(\.isHidden) { throw Self.everySheetHiddenError }
            let created = makeSpreadsheet(title: title)
            do {
                try addSheetsNow(sheets, in: created)
            } catch {
                // A sheet Sheets refuses (such as one with every visible row frozen) leaves nothing behind either.
                spreadsheets.removeAll { $0.id == created }
                throw error
            }
            id = created
            return []
        }
        return id!
    }

    func url(of spreadsheet: SpreadsheetID) -> URL {
        URL(string: "https://docs.google.com/spreadsheets/d/\(spreadsheet.rawValue)")!
    }

    func info(of spreadsheet: SpreadsheetID) async throws -> SpreadsheetInfo {
        try await connectToRead(spreadsheet)
        let index = try spreadsheetIndex(spreadsheet)
        return finishRead([], SpreadsheetInfo(title: spreadsheets[index].title, sheetTitles: spreadsheets[index].sheets.map(\.title)))
    }

    /// As the adapter sends it: one request adds the sheets plain, and the next styles the styled ones. That second
    /// request's failure (`refusesStyling`, or any other) is swallowed and leaves the sheets plain.
    func addSheets(_ sheets: [NewSheet], in spreadsheet: SpreadsheetID) async throws {
        guard !sheets.isEmpty else { return }
        try await write(in: spreadsheet) {
            try addSheetsNow(sheets.map { sheet in
                var plain = sheet
                plain.isStyled = false
                return plain
            }, in: spreadsheet)
            return Set(sheets.map(\.title))
        }
        let styled = sheets.filter(\.isStyled).map(\.title)
        guard !styled.isEmpty else { return }
        try? await write(in: spreadsheet) {
            if refusesStyling { throw GatewayError.rejected("Invalid requests[3].addBanding: the range is not valid.") }
            for title in styled {
                try mutateSheet(title, in: spreadsheet) { $0.takeAppStyle() }
            }
            return Set(styled)
        }
    }

    func readRows(sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[[String]]] {
        try await connectToRead(spreadsheet)
        return try finishRead(sheets, sheets.map { title in try withSheet(title, in: spreadsheet) { $0.displayedRows } })
    }

    func readContents(sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[[CellContent]]?] {
        try await connectToRead(spreadsheet)
        let index = try spreadsheetIndex(spreadsheet)
        return finishRead(sheets, sheets.map { title in
            spreadsheets[index].sheets.first(where: { $0.title == title })?.contentRows
        })
    }

    func readColumn(_ column: Int, sheets: [String], in spreadsheet: SpreadsheetID) async throws -> [[String]] {
        try await connectToRead(spreadsheet)
        return try finishRead(sheets, sheets.map { title in try withSheet(title, in: spreadsheet) { $0.displayedColumn(column) } })
    }

    func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws {
        guard !changes.isEmpty else { return }
        try await write(in: spreadsheet) {
            let index = try spreadsheetIndex(spreadsheet)
            // Applied to a copy, which replaces the spreadsheet only if every change succeeded.
            var copy = spreadsheets[index]
            var restyled: [String] = [], frozen: [String] = []
            for change in changes {
                guard let sheetIndex = copy.sheets.firstIndex(where: { $0.title == change.sheet }) else {
                    throw GatewayError.sheetNotFound(change.sheet)
                }
                try copy.sheets[sheetIndex].apply(change)
                if let error = copy.sheets[sheetIndex].freezeError { throw error }
                if case .restyle(let sheet) = change { restyled.append(sheet) }
                if case .freezeRows(_, let sheet) = change { frozen.append(sheet) }
            }
            spreadsheets[index] = copy
            restyles += restyled
            rowFreezes += frozen
            return Set(changes.map(\.sheet))
        }
    }

    /// Makes the next gateway call of any kind, reads included, throw `error` without applying anything, then resets.
    func failNextRequest(with error: GatewayError) {
        nextRequestError = error
    }

    /// Makes the next reading request (`info`, `readRows`, `readContents`, `readColumn`) stop before it connects and
    /// wait there until `resumeParkedRead()`. A test can then act at a point it knows, such as cancelling the task
    /// that reads: the read connects only after that, so it sees what was done meanwhile.
    func parkNextRead() {
        parksNextRead = true
    }

    /// Returns once a read is parked (`parkNextRead()`); at once when one already is.
    func waitUntilReadIsParked() async {
        guard parkedRead == nil else { return }
        await withCheckedContinuation { parkWatchers.append($0) }
    }

    /// Lets the parked read go on; does nothing when none is parked.
    func resumeParkedRead() {
        let read = parkedRead
        parkedRead = nil
        read?.resume()
    }

    // MARK: Teacher's view of the spreadsheet (never offline, never counted)

    /// A spreadsheet the teacher already has.
    func makeSpreadsheet(title: String) -> SpreadsheetID {
        let id = SpreadsheetID(rawValue: "fake-spreadsheet-\(nextNumber)")
        nextNumber += 1
        spreadsheets.append(FakeSpreadsheet(id: id, title: title))
        return id
    }

    /// A fake with the same spreadsheets, online, with no failure set up and nothing logged yet.
    func copy() -> InMemorySubjectSpreadsheet {
        let copy = InMemorySubjectSpreadsheet()
        copy.spreadsheets = spreadsheets
        copy.nextNumber = nextNumber
        return copy
    }

    /// Titles of every spreadsheet, in creation order.
    var spreadsheetTitles: [String] { spreadsheets.map(\.title) }

    func addTeacherSheet(_ title: String, rows: [[String]], in spreadsheet: SpreadsheetID) {
        // Google's default grid for a new sheet; the teacher's sheets are bigger than their content.
        try! addSheetsNow([NewSheet(title: title, rows: rows, hiddenRows: [], hiddenColumns: [])], in: spreadsheet,
                          minimumGrid: GridSize(rows: 1000, columns: 26))
    }

    func gridSize(_ sheet: String, in spreadsheet: SpreadsheetID) -> GridSize {
        try! withSheet(sheet, in: spreadsheet) { $0.gridSize }
    }

    func sheetTitles(of spreadsheet: SpreadsheetID) -> [String] {
        try! spreadsheets[spreadsheetIndex(spreadsheet)].sheets.map(\.title)
    }

    /// Same text as `readRows`, regardless of `isOffline`.
    func rows(_ sheet: String, in spreadsheet: SpreadsheetID) -> [[String]] {
        try! withSheet(sheet, in: spreadsheet) { $0.displayedRows }
    }

    func cell(_ sheet: String, _ a1: String, in spreadsheet: SpreadsheetID) -> FakeCell {
        let (row, column) = Self.position(of: a1)
        return try! withSheet(sheet, in: spreadsheet) { $0.cell(row: row, column: column) }
    }

    func isRowHidden(_ row: Int, sheet: String, in spreadsheet: SpreadsheetID) -> Bool {
        try! withSheet(sheet, in: spreadsheet) { $0.hiddenRows.contains(row) }
    }

    func isColumnHidden(_ column: Int, sheet: String, in spreadsheet: SpreadsheetID) -> Bool {
        try! withSheet(sheet, in: spreadsheet) { $0.hiddenColumns.contains(column) }
    }

    /// The sheet's look; nil for a sheet the app created unstyled, or the teacher made.
    func sheetStyle(_ sheet: String, in spreadsheet: SpreadsheetID) -> FakeSheetStyle? {
        try! withSheet(sheet, in: spreadsheet) { sheet in
            sheet.style.map { style in
                var style = style
                style.frozenRows = sheet.frozenRows
                style.frozenColumns = sheet.frozenColumns
                return style
            }
        }
    }

    /// The header row as the teacher sees it, banding or not (`FakeHeaderLook`).
    func headerLook(_ sheet: String, in spreadsheet: SpreadsheetID) -> FakeHeaderLook {
        try! withSheet(sheet, in: spreadsheet) { sheet in
            FakeHeaderLook(fill: sheet.headerFormat?.fill ?? sheet.style?.headerFill, text: sheet.headerFormat?.text,
                           isBold: sheet.headerFormat?.isBold ?? false)
        }
    }

    /// The sheet is hidden: listed only in Sheets' sheet list.
    func isSheetHidden(_ sheet: String, in spreadsheet: SpreadsheetID) -> Bool {
        try! withSheet(sheet, in: spreadsheet) { $0.isHidden }
    }

    func isTextColumn(_ column: Int, sheet: String, in spreadsheet: SpreadsheetID) -> Bool {
        try! withSheet(sheet, in: spreadsheet) { $0.textColumns.contains(column) }
    }

    func teacherRenameSheet(_ sheet: String, to title: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { $0.title = title }
    }

    func teacherAppendRow(_ values: [String], sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { $0.setRow(values.map(Self.content), at: $0.firstRowAfterContent) }
    }

    func teacherSetRow(_ values: [String], at row: Int, sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { $0.setRow(values.map(Self.content), at: row) }
    }

    func teacherInsertRow(at row: Int, sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { try $0.insert(.rows, at: row) }
    }

    func teacherInsertColumn(at column: Int, sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { try $0.insert(.columns, at: column) }
    }

    func teacherDeleteColumn(at column: Int, sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { try $0.delete(.columns, at: column) }
    }

    func teacherDeleteRow(at row: Int, sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { try $0.delete(.rows, at: row) }
    }

    func teacherMoveRow(from: Int, to: Int, sheet: String, in spreadsheet: SpreadsheetID) {
        try! mutateSheet(sheet, in: spreadsheet) { try $0.move(.rows, from: from, to: to) }
    }

    func teacherSetCell(_ content: CellContent, _ a1: String, sheet: String, in spreadsheet: SpreadsheetID) {
        let (row, column) = Self.position(of: a1)
        try! mutateSheet(sheet, in: spreadsheet) { $0.modifyCell(row: row, column: column) { $0.content = content } }
    }

    func teacherSetBackground(_ background: CellBackground, _ a1: String, sheet: String, in spreadsheet: SpreadsheetID) {
        let (row, column) = Self.position(of: a1)
        try! mutateSheet(sheet, in: spreadsheet) { $0.modifyCell(row: row, column: column) { $0.background = background } }
    }

    func teacherSetOtherFormatting(_ formatting: String?, _ a1: String, sheet: String, in spreadsheet: SpreadsheetID) {
        let (row, column) = Self.position(of: a1)
        try! mutateSheet(sheet, in: spreadsheet) { $0.modifyCell(row: row, column: column) { $0.otherFormatting = formatting } }
    }

    // MARK: Internals

    /// Every gateway call starts like a network call: other callers may run, then the connection is checked.
    /// A request of a cancelled task fails with `CancellationError` (or `failsCancelledRequestsWith`), as a network
    /// request of a cancelled task fails. `spreadsheet` is the one the call works on (nil when it creates one).
    private func connect(_ spreadsheet: SpreadsheetID?) async throws {
        await Task.yield()
        if Task.isCancelled { throw failsCancelledRequestsWith ?? CancellationError() }
        if let spreadsheet, cancelsRequests.contains(spreadsheet) { throw CancellationError() }
        if isInLowDataMode && DeferrableRequest.isDeferrable.get() { throw DeferredInLowDataMode() }
        if isOffline { throw GatewayError.offline }
        if let spreadsheet, let error = requestErrors[spreadsheet] { throw error }
        if let error = nextRequestError {
            nextRequestError = nil
            throw error
        }
    }

    /// A reading request's `connect`, after it waited parked when a test asked for it (`parkNextRead()`).
    private func connectToRead(_ spreadsheet: SpreadsheetID) async throws {
        if parksNextRead {
            parksNextRead = false
            await withCheckedContinuation { continuation in
                parkedRead = continuation
                let watchers = parkWatchers
                parkWatchers = []
                for watcher in watchers { watcher.resume() }
            }
        }
        try await connect(spreadsheet)
    }

    private func finishRead<T>(_ sheets: [String], _ result: T) -> T {
        reads.append(sheets.joined(separator: ", "))
        return result
    }

    /// Every mutating request: connect, the before-flag, apply (all or nothing), log the sheets it changed,
    /// the after-flag. `apply` returns the titles of the sheets it changed.
    private func write(in spreadsheet: SpreadsheetID?, _ apply: () throws -> Set<String>) async throws {
        try await connect(spreadsheet)
        if failNextBatchBeforeApplying {
            failNextBatchBeforeApplying = false
            throw GatewayError.offline
        }
        writeBatches.append(try apply())
        if failNextBatchAfterApplying {
            failNextBatchAfterApplying = false
            throw GatewayError.offline
        }
    }

    private func spreadsheetIndex(_ id: SpreadsheetID) throws -> Int {
        guard let index = spreadsheets.firstIndex(where: { $0.id == id }) else { throw GatewayError.spreadsheetNotFound }
        return index
    }

    /// All or none: a title that exists already (or repeats within `sheets`) is rejected, as Sheets rejects it.
    /// A new sheet's grid is exactly its rows by its widest row (at least 1 × 1), unless `minimumGrid` is larger.
    private func addSheetsNow(_ sheets: [NewSheet], in id: SpreadsheetID, minimumGrid: GridSize = GridSize(rows: 1, columns: 1)) throws {
        let index = try spreadsheetIndex(id)
        var copy = spreadsheets[index]
        if let error = Self.duplicateTitleError(in: copy.sheets.map(\.title) + sheets.map(\.title)) { throw error }
        for new in sheets {
            var sheet = FakeSheet(title: new.title, hiddenRows: new.hiddenRows, hiddenColumns: new.hiddenColumns,
                                  textColumns: new.textColumns, isHidden: new.isHidden)
            for (row, values) in new.rows.enumerated() {
                sheet.setRow(values.map(Self.content), at: row)
            }
            sheet.rowCount = max(minimumGrid.rows, new.rows.count)
            sheet.columnCount = max(minimumGrid.columns, new.rows.map(\.count).max() ?? 0)
            sheet.frozenRows = new.frozenRows
            sheet.frozenColumns = new.frozenColumns
            if new.isStyled { sheet.takeAppStyle() }
            if let error = sheet.freezeError { throw error }
            copy.sheets.append(sheet)
        }
        if !sheets.isEmpty, !copy.sheets.contains(where: { !$0.isHidden }) { throw Self.everySheetHiddenError }
        spreadsheets[index] = copy
    }

    /// What Sheets answers when a request would leave no sheet visible.
    private static let everySheetHiddenError = GatewayError.rejected("You can't hide all the sheets in a document.")

    /// What Sheets answers when a title appears twice, ignoring case (among the existing titles and the new ones, in
    /// that order). Lookups by title stay exact.
    private static func duplicateTitleError(in titles: [String]) -> GatewayError? {
        var seen: Set<String> = []
        for title in titles where !seen.insert(title.lowercased()).inserted {
            return .rejected("A sheet with the name \"\(title)\" already exists. Please enter another name.")
        }
        return nil
    }

    private func withSheet<T>(_ title: String, in id: SpreadsheetID, _ read: (FakeSheet) throws -> T) throws -> T {
        let index = try spreadsheetIndex(id)
        guard let sheet = spreadsheets[index].sheets.first(where: { $0.title == title }) else {
            throw GatewayError.sheetNotFound(title)
        }
        return try read(sheet)
    }

    private func mutateSheet(_ title: String, in id: SpreadsheetID, _ change: (inout FakeSheet) throws -> Void) throws {
        let index = try spreadsheetIndex(id)
        guard let sheetIndex = spreadsheets[index].sheets.firstIndex(where: { $0.title == title }) else {
            throw GatewayError.sheetNotFound(title)
        }
        try change(&spreadsheets[index].sheets[sheetIndex])
    }

    private static func content(_ text: String) -> CellContent {
        text.isEmpty ? .empty : .text(text)
    }

    /// "C12" → (row 11, column 2). Supports multi-letter columns ("AA1").
    private static func position(of a1: String) -> (row: Int, column: Int) {
        let letters = a1.prefix { $0.isLetter }.uppercased()
        let digits = a1.dropFirst(letters.count)
        let column = letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value - 64) } - 1
        guard column >= 0, let number = Int(digits), number >= 1 else { preconditionFailure("Bad A1 reference '\(a1)'") }
        return (number - 1, column)
    }
}
