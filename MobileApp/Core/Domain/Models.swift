import Foundation

struct SpreadsheetConnection: Codable, Equatable {
    var spreadsheetID: SpreadsheetID
    /// Set when the Subject shares a spreadsheet with others: sheet titles read "<prefix> - <Sheet>".
    var sheetPrefix: String?

    func title(of kind: SheetKind) -> String {
        guard let sheetPrefix else { return kind.rawValue }
        return "\(sheetPrefix) - \(kind.rawValue)"
    }
}

struct Subject: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var connection: SpreadsheetConnection?
}

struct Student: Identifiable, Codable, Equatable {
    let id: UUID
    var fullName: String
    var group: String
    var subgroup: String?
}

enum WorkKind: String, Codable, Equatable {
    case lab = "Lab"
    case individual = "Individual"
}

struct Work: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var kind: WorkKind
}

struct PreparedQuestion: Identifiable, Codable, Equatable {
    let id: UUID
    var workID: UUID
    var text: String
}

enum AnswerResult: Codable, Equatable {
    case answered
    case half
    case notAnswered
    case score(Int)
}

struct AskedQuestion: Codable, Equatable {
    var text: String
    var result: AnswerResult
}

struct Defense: Identifiable, Codable, Equatable {
    let id: UUID
    var studentID: UUID
    var workID: UUID
    var recordedAt: Date
    var askedQuestions: [AskedQuestion]
    var grade: Int?
    var note: String
}

/// The Group (or Subgroup) and Work the teacher is currently taking Defenses for.
struct Pair: Codable, Equatable {
    var subjectID: UUID
    var group: String
    var subgroup: String?
    var workID: UUID
    var startedAt: Date
}
