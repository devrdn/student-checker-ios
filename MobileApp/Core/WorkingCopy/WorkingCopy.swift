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

    init(subject: Subject, students: [Student] = [], works: [Work] = [], questions: [PreparedQuestion] = [],
         defenses: [Defense] = [], outbox: [OutboxOperation] = []) {
        self.subject = subject
        self.students = students
        self.works = works
        self.questions = questions
        self.defenses = defenses
        self.outbox = outbox
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        subject = try container.decode(Subject.self, forKey: .subject)
        students = try container.decodeIfPresent([Student].self, forKey: .students) ?? []
        works = try container.decodeIfPresent([Work].self, forKey: .works) ?? []
        questions = try container.decodeIfPresent([PreparedQuestion].self, forKey: .questions) ?? []
        defenses = try container.decodeIfPresent([Defense].self, forKey: .defenses) ?? []
        outbox = try container.decodeIfPresent([OutboxOperation].self, forKey: .outbox) ?? []
    }
}

/// Everything the app keeps on the phone. Sendable, so it can be saved off the main thread.
///
/// Evolving the file: a field the first release already wrote (`subjects`) is required and read with `decode`. A field
/// added later is optional, or has a default and is read with `decodeIfPresent`, so a file saved by an older version
/// still opens. `currentVersion` goes up only for a change an older app cannot read (a field renamed, removed or given
/// another meaning); a file with a higher version is refused, never overwritten.
nonisolated struct WorkingCopy: Codable, Equatable, Sendable {
    static let currentVersion = 1

    /// The version of the app that saved the file; a file without one was saved before versioning (version 1).
    var version = WorkingCopy.currentVersion
    var subjects: [SubjectState] = []
    var pair: Pair?
    /// When the automatic cleanup last ran; nil before the first time.
    var lastHousekeeping: Date?

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        subjects = try container.decode([SubjectState].self, forKey: .subjects)
        pair = try container.decodeIfPresent(Pair.self, forKey: .pair)
        lastHousekeeping = try container.decodeIfPresent(Date.self, forKey: .lastHousekeeping)
    }
}

enum WorkingCopyError: LocalizedError, Equatable {
    case savedByNewerVersion(Int)

    /// What the app shows at launch; it explains the problem on its own.
    var message: LocalizedStringResource {
        switch self {
        case .savedByNewerVersion: "This data was saved by a newer version of the app. Update the app to open it."
        }
    }

    var errorDescription: String? { String(localized: message) }
}
