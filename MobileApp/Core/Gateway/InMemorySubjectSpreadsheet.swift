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

/// A sheet's cells. Rows may be ragged; a missing cell is an empty cell. Hidden flags move with their row or column.
private struct FakeSheet {
    var title: String
    var cells: [[FakeCell]] = []
    var hiddenRows: Set<Int> = []
    var hiddenColumns: Set<Int> = []

    var columnCount: Int { cells.map(\.count).max() ?? 0 }

    func cell(row: Int, column: Int) -> FakeCell {
        guard row >= 0, column >= 0, row < cells.count, column < cells[row].count else { return FakeCell() }
        return cells[row][column]
    }

    mutating func modifyCell(row: Int, column: Int, _ change: (inout FakeCell) -> Void) {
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
        guard row >= 0 else { throw GatewayError.indexOutOfRange }
        setRow(values, at: row)
    }

    mutating func writeCell(_ content: CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int) throws {
        guard row >= 0, column >= 0 else { throw GatewayError.indexOutOfRange }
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
            guard (0...cells.count).contains(index) else { throw GatewayError.indexOutOfRange }
            cells.insert([], at: index)
            hiddenRows = Set(hiddenRows.map { $0 >= index ? $0 + 1 : $0 })
        case .columns:
            guard (0...columnCount).contains(index) else { throw GatewayError.indexOutOfRange }
            for row in cells.indices where cells[row].count > index {
                cells[row].insert(FakeCell(), at: index)
            }
            hiddenColumns = Set(hiddenColumns.map { $0 >= index ? $0 + 1 : $0 })
        }
    }

    mutating func delete(_ dimension: Dimension, at index: Int) throws {
        switch dimension {
        case .rows:
            guard (0..<cells.count).contains(index) else { throw GatewayError.indexOutOfRange }
            cells.remove(at: index)
            hiddenRows = Set(hiddenRows.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
        case .columns:
            guard (0..<columnCount).contains(index) else { throw GatewayError.indexOutOfRange }
            for row in cells.indices where cells[row].count > index {
                cells[row].remove(at: index)
            }
            hiddenColumns = Set(hiddenColumns.filter { $0 != index }.map { $0 > index ? $0 - 1 : $0 })
        }
    }

    mutating func move(_ dimension: Dimension, from: Int, to: Int) throws {
        switch dimension {
        case .rows:
            guard cells.indices.contains(from), cells.indices.contains(to) else { throw GatewayError.indexOutOfRange }
            cells.insert(cells.remove(at: from), at: to)
            hiddenRows = Self.moved(hiddenRows, count: cells.count, from: from, to: to)
        case .columns:
            let width = columnCount
            guard (0..<width).contains(from), (0..<width).contains(to) else { throw GatewayError.indexOutOfRange }
            for row in cells.indices {
                while cells[row].count < width { cells[row].append(FakeCell()) }
                cells[row].insert(cells[row].remove(at: from), at: to)
            }
            hiddenColumns = Self.moved(hiddenColumns, count: width, from: from, to: to)
        }
    }

    private static func moved(_ hidden: Set<Int>, count: Int, from: Int, to: Int) -> Set<Int> {
        var flags = (0..<count).map { hidden.contains($0) }
        flags.insert(flags.remove(at: from), at: to)
        return Set(flags.indices.filter { flags[$0] })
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
    /// The next mutating request throws `.offline` without applying anything, then resets.
    var failNextBatchBeforeApplying = false
    /// The next mutating request applies, then throws `.offline` and resets (a lost response).
    var failNextBatchAfterApplying = false
    /// The sheet title each reading request read, in order (`""` for `sheetTitles`).
    private(set) var reads: [String] = []
    /// For each mutating request that applied, the titles of the sheets it changed.
    private(set) var writeBatches: [Set<String>] = []
    var readCount: Int { reads.count }
    var writeBatchCount: Int { writeBatches.count }

    private var spreadsheets: [FakeSpreadsheet] = []
    private var nextNumber = 1

    // MARK: Gateway

    func createSpreadsheet(title: String) async throws -> SpreadsheetID {
        var id: SpreadsheetID?
        try await write { id = makeSpreadsheet(title: title); return [] }
        return id!
    }

    func url(of spreadsheet: SpreadsheetID) -> URL {
        URL(string: "https://docs.google.com/spreadsheets/d/\(spreadsheet.rawValue)")!
    }

    func sheetTitles(in spreadsheet: SpreadsheetID) async throws -> [String] {
        try await connect()
        return try finishRead("", sheetTitles(ofExisting: spreadsheet))
    }

    func addSheet(title: String, rows: [[String]], hiddenRows: Set<Int>, hiddenColumns: Set<Int>, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try addSheetNow(title: title, rows: rows, hiddenRows: hiddenRows, hiddenColumns: hiddenColumns, in: spreadsheet)
            return [title]
        }
    }

    func readRows(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[String]] {
        try await connect()
        return try finishRead(sheet, withSheet(sheet, in: spreadsheet) { $0.displayedRows })
    }

    func readContents(sheet: String, in spreadsheet: SpreadsheetID) async throws -> [[CellContent]] {
        try await connect()
        return try finishRead(sheet, withSheet(sheet, in: spreadsheet) { $0.contentRows })
    }

    func readColumn(_ column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws -> [String] {
        try await connect()
        return try finishRead(sheet, withSheet(sheet, in: spreadsheet) { $0.displayedColumn(column) })
    }

    func batchUpdate(_ changes: [SheetChange], in spreadsheet: SpreadsheetID) async throws {
        guard !changes.isEmpty else { return }
        try await write {
            let index = try spreadsheetIndex(spreadsheet)
            // Applied to a copy, which replaces the spreadsheet only if every change succeeded.
            var copy = spreadsheets[index]
            for change in changes {
                guard let sheetIndex = copy.sheets.firstIndex(where: { $0.title == change.sheet }) else {
                    throw GatewayError.sheetNotFound(change.sheet)
                }
                try copy.sheets[sheetIndex].apply(change)
            }
            spreadsheets[index] = copy
            return Set(changes.map(\.sheet))
        }
    }

    func appendRow(_ values: [CellContent], sheet: String, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try mutateSheet(sheet, in: spreadsheet) { $0.setRow(values, at: $0.firstRowAfterContent) }
            return [sheet]
        }
    }

    func updateRow(_ values: [CellContent], at row: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try mutateSheet(sheet, in: spreadsheet) { try $0.writeRow(values, at: row) }
            return [sheet]
        }
    }

    func insert(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try mutateSheet(sheet, in: spreadsheet) { try $0.insert(dimension, at: index) }
            return [sheet]
        }
    }

    func delete(_ dimension: Dimension, at index: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try mutateSheet(sheet, in: spreadsheet) { try $0.delete(dimension, at: index) }
            return [sheet]
        }
    }

    func move(_ dimension: Dimension, from: Int, to: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try mutateSheet(sheet, in: spreadsheet) { try $0.move(dimension, from: from, to: to) }
            return [sheet]
        }
    }

    func writeCell(_ content: CellContent, note: NoteUpdate, whiteBackground: Bool, row: Int, column: Int, sheet: String, in spreadsheet: SpreadsheetID) async throws {
        try await write {
            try mutateSheet(sheet, in: spreadsheet) {
                try $0.writeCell(content, note: note, whiteBackground: whiteBackground, row: row, column: column)
            }
            return [sheet]
        }
    }

    // MARK: Teacher's view of the spreadsheet (never offline, never counted)

    /// A spreadsheet the teacher already has.
    func makeSpreadsheet(title: String) -> SpreadsheetID {
        let id = SpreadsheetID(rawValue: "fake-spreadsheet-\(nextNumber)")
        nextNumber += 1
        spreadsheets.append(FakeSpreadsheet(id: id, title: title))
        return id
    }

    /// Titles of every spreadsheet, in creation order.
    var spreadsheetTitles: [String] { spreadsheets.map(\.title) }

    func addTeacherSheet(_ title: String, rows: [[String]], in spreadsheet: SpreadsheetID) {
        try! addSheetNow(title: title, rows: rows, hiddenRows: [], hiddenColumns: [], in: spreadsheet)
    }

    func sheetTitles(of spreadsheet: SpreadsheetID) -> [String] {
        try! sheetTitles(ofExisting: spreadsheet)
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
    private func connect() async throws {
        await Task.yield()
        if isOffline { throw GatewayError.offline }
    }

    private func finishRead<T>(_ sheet: String, _ result: T) -> T {
        reads.append(sheet)
        return result
    }

    /// Every mutating request: connect, the before-flag, apply (all or nothing), log the sheets it changed,
    /// the after-flag. `apply` returns the titles of the sheets it changed.
    private func write(_ apply: () throws -> Set<String>) async throws {
        try await connect()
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

    private func sheetTitles(ofExisting id: SpreadsheetID) throws -> [String] {
        try spreadsheets[spreadsheetIndex(id)].sheets.map(\.title)
    }

    private func addSheetNow(title: String, rows: [[String]], hiddenRows: Set<Int>, hiddenColumns: Set<Int>, in id: SpreadsheetID) throws {
        let index = try spreadsheetIndex(id)
        precondition(!spreadsheets[index].sheets.contains { $0.title == title }, "Sheet '\(title)' already exists")
        var sheet = FakeSheet(title: title, hiddenRows: hiddenRows, hiddenColumns: hiddenColumns)
        for (row, values) in rows.enumerated() {
            sheet.setRow(values.map(Self.content), at: row)
        }
        spreadsheets[index].sheets.append(sheet)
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
