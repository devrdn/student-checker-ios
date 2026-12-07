import Foundation

/// A change made on the phone that has not reached the spreadsheet yet. Each names the item by ID;
/// push writes the item as it is on the phone at that moment.
nonisolated enum OutboxOperation: Codable, Equatable, Sendable {
    case upsertStudent(UUID), upsertWork(UUID), upsertQuestion(UUID), deleteQuestion(UUID),
         upsertJournal(UUID), deleteJournal(UUID), refreshSummaryCell(studentID: UUID, workID: UUID)
}

nonisolated struct SubjectState: Codable, Equatable, Sendable {
    var subject: Subject
    var students: [Student] = []
    var works: [Work] = []
    var questions: [PreparedQuestion] = []
    var defenses: [Defense] = []
    var outbox: [OutboxOperation] = []
}

/// Everything the app keeps on the phone. Sendable, so it can be saved off the main thread.
nonisolated struct WorkingCopy: Codable, Equatable, Sendable {
    var subjects: [SubjectState] = []
    var pair: Pair?
    /// When the automatic cleanup last ran; nil before the first time.
    var lastHousekeeping: Date?
}
