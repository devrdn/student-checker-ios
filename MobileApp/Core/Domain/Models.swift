import Foundation

nonisolated struct SpreadsheetConnection: Codable, Equatable, Sendable {
    var spreadsheetID: SpreadsheetID
    /// Set when the Subject shares a spreadsheet with others: sheet titles read "<prefix> - <Sheet>".
    var sheetPrefix: String?

    func title(of kind: SheetKind) -> String {
        Self.title(of: kind, prefix: sheetPrefix)
    }

    static func title(of kind: SheetKind, prefix: String?) -> String {
        guard let prefix else { return kind.rawValue }
        return "\(prefix) - \(kind.rawValue)"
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

/// The Group (or Subgroup) and Work the teacher is currently taking Defenses for.
nonisolated struct Pair: Codable, Equatable, Sendable {
    var subjectID: UUID
    var group: String
    var subgroup: String?
    var workID: UUID
    var startedAt: Date
}
