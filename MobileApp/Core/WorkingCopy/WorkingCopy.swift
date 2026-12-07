import Foundation

/// A change made on the phone that has not reached the spreadsheet yet. Each names the item by ID;
/// push writes the item as it is on the phone at that moment.
enum OutboxOperation: Codable, Equatable {
    case upsertStudent(UUID), upsertWork(UUID), upsertQuestion(UUID), deleteQuestion(UUID),
         upsertJournal(UUID), deleteJournal(UUID), refreshSummaryCell(studentID: UUID, workID: UUID)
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
