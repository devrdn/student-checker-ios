import Foundation

/// How a connection titles its service sheets.
nonisolated enum SheetTitleStyle: String, Codable, Sendable {
    /// Before version 3: "<prefix> - <Sheet>", or "<Sheet>" without a prefix; sheets visible.
    case spaced
    /// "<prefix>-<Sheet>"; service sheets hidden.
    case joined
}

nonisolated struct SpreadsheetConnection: Codable, Equatable, Sendable {
    var spreadsheetID: SpreadsheetID
    /// The Subject's name as the service sheets' titles spell it; nil only for a spaced connection that took over the
    /// unprefixed sheets of a spreadsheet made for the Subject.
    var sheetPrefix: String?
    /// A connection saved before version 3 has none: it is `.spaced`, and keeps the titles it had.
    var titleStyle: SheetTitleStyle

    init(spreadsheetID: SpreadsheetID, sheetPrefix: String?, titleStyle: SheetTitleStyle) {
        self.spreadsheetID = spreadsheetID
        self.sheetPrefix = sheetPrefix
        self.titleStyle = titleStyle
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        spreadsheetID = try container.decode(SpreadsheetID.self, forKey: .spreadsheetID)
        sheetPrefix = try container.decodeIfPresent(String.self, forKey: .sheetPrefix)
        titleStyle = try container.decodeIfPresent(SheetTitleStyle.self, forKey: .titleStyle) ?? .spaced
    }

    func title(of kind: SheetKind) -> String {
        Self.title(of: kind, prefix: sheetPrefix, style: titleStyle)
    }

    static func title(of kind: SheetKind, prefix: String?, style: SheetTitleStyle) -> String {
        guard let prefix else { return kind.rawValue }
        switch style {
        case .spaced: return "\(prefix) - \(kind.rawValue)"
        case .joined: return "\(prefix)-\(kind.rawValue)"
        }
    }

    /// The title of a Group's sheet (`GroupSheetLayout.title`), with " (Group)" added when it equals one of this
    /// connection's service sheet titles ignoring case, as Sheets compares titles (a Group named "Students").
    func groupSheetTitle(subject: String, group: String) -> String {
        groupSheetTitles(subject: subject, groups: [group])[group]!
    }

    /// `groupSheetTitle(subject:group:)` of each of `groups`, by Group: the service titles are lowercased once for all.
    func groupSheetTitles(subject: String, groups: some Sequence<String>) -> [String: String] {
        let serviceTitles = Set(SheetKind.allCases.map { title(of: $0).lowercased() })
        var titles: [String: String] = [:]
        for group in groups where titles[group] == nil {
            let title = GroupSheetLayout.title(subject: subject, group: group)
            titles[group] = serviceTitles.contains(title.lowercased()) ? "\(title) (Group)" : title
        }
        return titles
    }
}

nonisolated struct Subject: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var connection: SpreadsheetConnection?
}

nonisolated struct Student: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var fullName: String
    var group: String
    var subgroup: String?
}

nonisolated enum WorkKind: String, Codable, Equatable, Sendable {
    case lab = "Lab"
    case individual = "Individual"
}

nonisolated struct Work: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var kind: WorkKind
}

nonisolated struct PreparedQuestion: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var workID: UUID
    var text: String
}

nonisolated enum AnswerResult: Codable, Equatable, Sendable {
    case answered
    case half
    case notAnswered
    case score(Int)
}

nonisolated struct AskedQuestion: Codable, Equatable, Sendable {
    var text: String
    var result: AnswerResult
}

nonisolated struct Defense: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var studentID: UUID
    var workID: UUID
    var recordedAt: Date
    var askedQuestions: [AskedQuestion]
    var grade: Int?
    var note: String
}
