import Foundation

/// A change made on the phone that has not reached the spreadsheet yet.
/// Placeholder: it has no cases until the outbox is built; the one `placeholder` case exists only so
/// the type can be encoded and decoded, and is never created.
enum OutboxOperation: Codable, Equatable {
    case placeholder
}

struct SubjectState: Codable, Equatable {
    var subject: Subject
    var students: [Student] = []
    var works: [Work] = []
    var questions: [PreparedQuestion] = []
    var defenses: [Defense] = []
    var outbox: [OutboxOperation] = []
}

/// Everything the app keeps on the phone.
struct WorkingCopy: Codable, Equatable {
    var subjects: [SubjectState] = []
    var pair: Pair?
}
