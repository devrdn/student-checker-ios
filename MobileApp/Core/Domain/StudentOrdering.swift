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
        // Each surname is taken once, not on every comparison.
        map { (student: $0, surname: $0.surname) }
            .sorted { a, b in
                let bySurname = a.surname.localizedCaseInsensitiveCompare(b.surname)
                if bySurname != .orderedSame { return bySurname == .orderedAscending }
                let byName = a.student.fullName.localizedCaseInsensitiveCompare(b.student.fullName)
                if byName != .orderedSame { return byName == .orderedAscending }
                return a.student.id.uuidString < b.student.id.uuidString
            }
            .map(\.student)
    }
}

extension Student {
    /// True when every whitespace-separated token of the query is found, ignoring case and diacritics, inside some word of the full name. An empty query matches everyone.
    func matches(query: String) -> Bool {
        let tokens = query.split(whereSeparator: \.isWhitespace)
        let words = fullName.split(whereSeparator: \.isWhitespace)
        return tokens.allSatisfy { token in
            words.contains { $0.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }
}

extension Array where Element == Student {
    /// The matching Students: the selected Subgroup (or the Group when there is no Subgroup) first, then the rest.
    /// Keeps the list's order within each part, so call it on a list sorted by surname.
    func searched(query: String, group: String?, subgroup: String?) -> [Student] {
        let matching = filter { $0.matches(query: query) }
        let isFirst: (Student) -> Bool = { student in
            guard let group else { return false }
            guard let subgroup else { return student.group == group }
            return student.group == group && student.subgroup == subgroup
        }
        return matching.filter(isFirst) + matching.filter { !isFirst($0) }
    }
}
