import Foundation

/// A change made on the phone that has not reached the spreadsheet yet. Each names the item by ID;
/// push writes the item as it is on the phone at that moment.
nonisolated enum OutboxOperation: Codable, Equatable, Sendable {
    case upsertStudent(UUID), upsertWork(UUID), upsertQuestion(UUID), deleteQuestion(UUID),
         upsertJournal(UUID), deleteJournal(UUID), refreshSummaryCell(studentID: UUID, workID: UUID)
    /// The teacher removed the Student in the app: their Students row and Group sheet row go (version 2 on).
    case deleteStudent(UUID)
}

nonisolated struct SubjectState: Codable, Equatable, Sendable {
    var subject: Subject
    var students: [Student] = []
    var works: [Work] = []
    var questions: [PreparedQuestion] = []
    var defenses: [Defense] = []
    var outbox: [OutboxOperation] = []
    /// Students who left the list (removed in the app, or by hand in the spreadsheet and found by a pull) while the
    /// phone holds Defenses of theirs, as they were when they left; kept up by `keepRemovedStudents(formerlyListed:)`.
    /// A Student removed before version 2 is not among them.
    var removedStudents: [Student] = []
    /// The Group sheets the app lays out and reads on every layout besides those of the Groups the Students have now,
    /// as the last successful layout left them: the Group sheets that had Students (`GroupSheets`). Emptied when the
    /// Subject is connected or disconnected.
    var groupSheetTitles: [String] = []

    init(subject: Subject, students: [Student] = [], works: [Work] = [], questions: [PreparedQuestion] = [],
         defenses: [Defense] = [], outbox: [OutboxOperation] = [], removedStudents: [Student] = [],
         groupSheetTitles: [String] = []) {
        self.subject = subject
        self.students = students
        self.works = works
        self.questions = questions
        self.defenses = defenses
        self.outbox = outbox
        self.removedStudents = removedStudents
        self.groupSheetTitles = groupSheetTitles
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        subject = try container.decode(Subject.self, forKey: .subject)
        students = try container.decodeIfPresent([Student].self, forKey: .students) ?? []
        works = try container.decodeIfPresent([Work].self, forKey: .works) ?? []
        questions = try container.decodeIfPresent([PreparedQuestion].self, forKey: .questions) ?? []
        defenses = try container.decodeIfPresent([Defense].self, forKey: .defenses) ?? []
        outbox = try container.decodeIfPresent([OutboxOperation].self, forKey: .outbox) ?? []
        removedStudents = try container.decodeIfPresent([Student].self, forKey: .removedStudents) ?? []
        groupSheetTitles = try container.decodeIfPresent([String].self, forKey: .groupSheetTitles) ?? []
    }

    /// Call after the Students or Defenses changed: `formerlyListed`, the Students listed before the change, who are
    /// no longer listed join `removedStudents`. Then `removedStudents` keeps only the Students not listed (a pull may
    /// list one again) who still have a Defense on the phone.
    mutating func keepRemovedStudents(formerlyListed: [Student] = []) {
        let listed = Set(students.map(\.id))
        let left = formerlyListed.filter { !listed.contains($0.id) }
        guard !left.isEmpty || !removedStudents.isEmpty else { return }
        let withDefenses = Set(defenses.map(\.studentID))
        removedStudents = (removedStudents + left).filter { !listed.contains($0.id) && withDefenses.contains($0.id) }
    }
}

/// Everything the app keeps on the phone. Sendable, so it can be saved off the main thread.
///
/// Evolving the file: a field the first release already wrote (`subjects`) is required and read with `decode`. A field
/// added later is optional, or has a default and is read with `decodeIfPresent`, so a file saved by an older version
/// still opens. `currentVersion` goes up only for a change an older app cannot read (a field renamed, removed or given
/// another meaning); a file with a higher version is refused, never overwritten.
///
/// Version 2 added `OutboxOperation.deleteStudent` and `SubjectState.removedStudents`: an app of version 1 could not
/// read an outbox holding the new operation.
///
/// Version 3 added `SpreadsheetConnection.titleStyle`: a version-2 app would read a joined connection as unprefixed
/// sheets.
///
/// A file saved before Plan 5 may hold the `pair` key of the pair the teacher had started; it is not read, and the
/// next save leaves it out.
nonisolated struct WorkingCopy: Codable, Equatable, Sendable {
    static let currentVersion = 3

    /// The version of the app that saved the file; a file without one was saved before versioning (version 1).
    var version = WorkingCopy.currentVersion
    var subjects: [SubjectState] = []
    /// When the automatic cleanup last ran; nil before the first time.
    var lastHousekeeping: Date?
    /// The "Sync Automatically" switch: off, the app syncs only when the teacher asks (TeacherSession+AutoSync.swift).
    var syncsAutomatically = true

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        subjects = try container.decode([SubjectState].self, forKey: .subjects)
        lastHousekeeping = try container.decodeIfPresent(Date.self, forKey: .lastHousekeeping)
        syncsAutomatically = try container.decodeIfPresent(Bool.self, forKey: .syncsAutomatically) ?? true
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
