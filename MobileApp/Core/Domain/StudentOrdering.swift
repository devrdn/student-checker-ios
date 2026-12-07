import Foundation

/// Trims a name and collapses runs of inner whitespace to a single space.
func normalizedName(_ raw: String) -> String {
    raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

extension Student {
    /// The first word of the full name.
    var surname: String {
        fullName.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? fullName
    }
}

extension Array where Element == Student {
    /// By surname, then full name, then ID.
    func sortedBySurname() -> [Student] {
        sorted { a, b in
            let bySurname = a.surname.localizedCaseInsensitiveCompare(b.surname)
            if bySurname != .orderedSame { return bySurname == .orderedAscending }
            let byName = a.fullName.localizedCaseInsensitiveCompare(b.fullName)
            if byName != .orderedSame { return byName == .orderedAscending }
            return a.id.uuidString < b.id.uuidString
        }
    }
}
