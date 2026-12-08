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

/// One row an ID-keyed sheet's push brings to the sheet.
enum RowWrite: Equatable {
    /// `cells[0]` is `.id(id)`.
    case upsert(id: UUID, cells: [CellContent])
    case delete(id: UUID)
}

/// The ID column of one ID-keyed sheet as the changes planned so far leave it. A new row goes just below the last
/// non-empty ID cell, inserted before it is written, so a teacher's row without an ID further down moves down
/// instead of being overwritten.
struct IDColumnPlan {
    private let sheet: IDKeyedSheet
    /// What row i of the sheet holds in column A.
    private enum Slot: Equatable {
        case id(UUID), text, blank
    }

    private var column: [Slot]

    /// `idColumn` is column A as `readColumn` returns it.
    init(_ sheet: IDKeyedSheet, idColumn: [String]) {
        self.sheet = sheet
        column = idColumn.map { text in
            UUID(sheetCell: text).map(Slot.id) ?? (text.isEmpty ? .blank : .text)
        }
    }

    /// The changes that make `write`; later calls see the rows earlier ones inserted or deleted.
    mutating func changes(for write: RowWrite) -> [SheetChange] {
        switch write {
        case .upsert(let id, let cells):
            if let row = row(of: id) {
                return [.writeRow(cells, row: row, sheet: sheet.title)]
            }
            let row = max(column.count, sheet.firstDataRow)
            column += Array(repeating: .blank, count: row - column.count)
            column.insert(.id(id), at: row)
            return [.insert(.rows, at: row, sheet: sheet.title), .writeRow(cells, row: row, sheet: sheet.title)]
        case .delete(let id):
            guard let row = row(of: id) else { return [] }
            column.remove(at: row)
            // `readColumn` drops trailing empty cells, so a later new row must not land below them.
            while column.last == .blank { column.removeLast() }
            return [.delete(.rows, at: row, sheet: sheet.title)]
        }
    }

    private func row(of id: UUID) -> Int? {
        column.indices.dropFirst(sheet.firstDataRow).first { column[$0] == .id(id) }
    }
}
