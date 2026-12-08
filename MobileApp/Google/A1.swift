import Foundation

/// Sheet titles and column letters in Google Sheets' A1 notation.
nonisolated enum A1 {
    /// A title as it appears in a range: in single quotes, with each quote inside doubled.
    /// "Students" → "'Students'", "Teacher's C++" → "'Teacher''s C++'"
    static func quoted(_ title: String) -> String {
        "'" + title.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// The letters of a 0-based column: 0 → "A", 25 → "Z", 26 → "AA"
    static func column(_ index: Int) -> String {
        precondition(index >= 0, "Column \(index) has no letters")
        var letters = "", rest = index + 1
        while rest > 0 {
            letters = String(UnicodeScalar(UInt8(65 + (rest - 1) % 26))) + letters
            rest = (rest - 1) / 26
        }
        return letters
    }
}
