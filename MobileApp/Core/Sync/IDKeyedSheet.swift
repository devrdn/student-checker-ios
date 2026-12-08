import Foundation

/// A data row of an ID-keyed sheet as read: its 0-based sheet row and displayed cells.
struct SheetRow {
    let row: Int
    let cells: [String]

    /// A missing cell reads as "".
    func text(_ column: Int) -> String {
        column < cells.count ? cells[column] : ""
    }

    /// Column A by the ID rule.
    var id: UUID? { UUID(sheetCell: text(0)) }
}

/// Students, Works, Questions or Journal of a connected Subject: data below `kind.headerRows`, the ID in column A.
struct IDKeyedSheet {
    let kind: SheetKind
    let title: String

    init(_ kind: SheetKind, in connection: SpreadsheetConnection) {
        self.kind = kind
        title = connection.title(of: kind)
    }

    var firstDataRow: Int { kind.headerRows.count }

    /// `rows` is the whole sheet as `readRows` returns it.
    func dataRows(_ rows: [[String]]) -> [SheetRow] {
        rows.enumerated().dropFirst(firstDataRow).map { SheetRow(row: $0.offset, cells: $0.element) }
    }
}

/// The IDs of one pull of one sheet. A row keeps a usable ID that no earlier claimed row has; otherwise it gets a
/// new one. `changes` holds, in claim order, `[.id(id)] + (rewriting ?? [])` written to column A onwards for a row
/// with a new ID. A row that keeps its ID (possibly retyped, which stays as typed) but has `rewriting` gets only
/// those cells, from column B onwards, written.
struct IDClaims {
    private let sheet: IDKeyedSheet
    private var seen = Set<UUID>()
    private(set) var changes: [SheetChange] = []

    init(sheet: IDKeyedSheet) {
        self.sheet = sheet
    }

    mutating func claim(_ row: SheetRow, rewriting: [CellContent]? = nil) -> UUID {
        if let existing = row.id, !seen.contains(existing) {
            seen.insert(existing)
            for (offset, content) in (rewriting ?? []).enumerated() {
                changes.append(.writeCell(content, note: .keep, whiteBackground: false, row: row.row, column: offset + 1, sheet: sheet.title))
            }
            return existing
        }
        let id = UUID()
        seen.insert(id)
        changes.append(.writeRow([.id(id)] + (rewriting ?? []), row: row.row, sheet: sheet.title))
        return id
    }
}
