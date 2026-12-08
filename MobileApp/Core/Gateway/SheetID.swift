import Foundation

extension UUID {
    /// The one ID rule: the cell's text, trimmed of whitespace and newlines, parsed as a UUID in any letter case.
    init?(sheetCell text: String) {
        self.init(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

extension CellContent {
    /// How the app writes an ID: `.text(id.uuidString)`.
    static func id(_ id: UUID) -> CellContent {
        .text(id.uuidString)
    }
}
