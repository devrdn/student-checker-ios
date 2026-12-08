import Foundation
import Testing
@testable import MobileApp

/// A teacher's phone and spreadsheet: a session wired to an in-memory spreadsheet with an adjustable clock.
@MainActor
final class TestWorld {
    let sheets = InMemorySubjectSpreadsheet()
    let store: any WorkingCopyStore
    var now: Date { didSet { clock.now = now } }
    private(set) var session: TeacherSession
    private let clock: Clock

    /// Mutable "today" that the session's closure reads, so it can be captured before `self` is initialised.
    private final class Clock {
        var now: Date
        init(now: Date) { self.now = now }
    }

    init(store: any WorkingCopyStore = InMemoryWorkingCopyStore(), today: String = "2026-09-15") throws {
        let start = Self.noonUTC(of: today)
        let clock = Clock(now: start)
        self.clock = clock
        self.store = store
        self.now = start
        self.session = try Self.makeSession(gateway: sheets, store: store, clock: clock)
    }

    func setToday(_ day: String) {
        now = Self.noonUTC(of: day)
    }

    /// Like quitting and reopening the app: waits for the last save to reach the store, then loads a new session from it.
    func restart() async throws {
        try await store.flush()
        session = try Self.makeSession(gateway: sheets, store: store, clock: clock)
    }

    /// A new empty directory inside the system's temporary directory.
    static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// The unprefixed title of a sheet in a spreadsheet the app created.
    func sheet(_ kind: SheetKind) -> String { kind.rawValue }

    /// A Subject connected to a new spreadsheet, with the given rows added by the teacher and pulled.
    func connectedSubject(_ name: String = "Web development", students: [[String]] = [], works: [[String]] = [], questions: [[String]] = []) async throws -> (subject: Subject, spreadsheet: SpreadsheetID) {
        let subject = try session.createSubject(name: name)
        try await session.connectToNewSpreadsheet(subjectID: subject.id)
        let spreadsheet = try #require(session.subjects.first { $0.id == subject.id }?.connection?.spreadsheetID)
        for row in students { sheets.teacherAppendRow(row, sheet: sheet(.students), in: spreadsheet) }
        for row in works { sheets.teacherAppendRow(row, sheet: sheet(.works), in: spreadsheet) }
        for row in questions { sheets.teacherAppendRow(row, sheet: sheet(.questions), in: spreadsheet) }
        try await session.syncNow()
        return (subject, spreadsheet)
    }

    private static func makeSession(gateway: InMemorySubjectSpreadsheet, store: any WorkingCopyStore, clock: Clock) throws -> TeacherSession {
        try TeacherSession(gateway: gateway, store: store, now: { clock.now }, timeZone: TimeZone(identifier: "UTC")!)
    }

    private static func noonUTC(of day: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: "\(day)T12:00:00Z")!
    }
}

/// The reference data set of the spec's Device footprint budgets: one Subject with 500 Students, 30 Works and
/// 3000 Defenses.
struct ReferenceDataSet {
    let subject: Subject
    /// Sorted by surname.
    let students: [Student]
    let works: [Work]
}

extension ReferenceDataSet {
    /// The teacher's lists as rows of the Students, Works and Questions sheets, without IDs: 500 Students in
    /// 20 Groups, 29 Labs and a Coursework, three Prepared Questions each.
    static func teacherRows() -> (students: [[String]], works: [[String]], questions: [[String]]) {
        let surnames = [
            "Shevchenko", "Shevchuk", "Shevtsova", "Sheremet", "Shapoval", "Shulha", "Savchenko", "Sydorenko", "Stepanenko", "Semenko",
            "Kovalenko", "Bondarenko", "Tkachenko", "Kravchenko", "Oliinyk", "Melnyk", "Boiko", "Kovalchuk", "Polishchuk", "Lysenko",
            "Marchenko", "Rudenko", "Moroz", "Pavlenko", "Kozak", "Karpenko", "Klymenko", "Ponomarenko", "Levchenko", "Vasylenko",
            "Petrenko", "Ivanenko", "Antonenko", "Hrytsenko", "Fedorenko", "Yakovenko", "Zinchenko", "Mazur", "Kushnir", "Tkachuk",
            "Honcharenko", "Romanenko", "Bilyk", "Holub", "Dmytrenko", "Nazarenko", "Ostapenko", "Prykhodko", "Mykhailenko", "Zakharchenko",
        ]
        let firstNames = ["Taras", "Olena", "Ivan", "Mariia", "Andrii", "Oksana", "Dmytro", "Iryna", "Petro", "Sofiia"]
        let students = (0..<500).map { i in
            let group = "2\(1 + i / 100)-\(1 + i / 25 % 4)"
            return ["", "\(surnames[i % 50]) \(firstNames[i / 50])", group, "\(group)/\(1 + i % 2)"]
        }
        let workNames = (1...29).map { "Lab \($0)" } + ["Coursework"]
        let works = workNames.map { ["", $0, $0 == "Coursework" ? "Individual" : "Lab"] }
        let questions = workNames.flatMap { name in
            ["What does \(name) build, step by step?", "Which edge cases does \(name) handle?", "How would you test \(name)?"]
                .map { ["", name, $0] }
        }
        return (students, works, questions)
    }
}

extension TestWorld {
    /// Builds the reference data set through the session. The teacher's lists (`ReferenceDataSet.teacherRows()`)
    /// are pulled from the spreadsheet; then, for every Work, a pair records 100 Defenses of 90 Students (10 of them
    /// twice) with the spreadsheet offline, so pushes fail fast and the Defenses stay pending. Leaves the spreadsheet
    /// offline and the pair on the last Work.
    func buildReferenceDataSet() async throws -> ReferenceDataSet {
        let lists = ReferenceDataSet.teacherRows()
        let (subject, _) = try await connectedSubject(students: lists.students, works: lists.works, questions: lists.questions)
        let pulledStudents = session.students(subjectID: subject.id)
        let pulledWorks = session.works(subjectID: subject.id)

        sheets.isOffline = true
        let semesterStart = Self.noonUTC(of: "2026-09-01")
        let results: [AnswerResult] = [.answered, .half, .notAnswered, .score(7), .answered, .score(9)]
        for (w, work) in pulledWorks.enumerated() {
            now = semesterStart.addingTimeInterval(Double(w) * 3 * 86_400)
            try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: work.id)
            let prepared = session.preparedQuestions(subjectID: subject.id, workID: work.id)
            for k in 0..<100 {
                now = now.addingTimeInterval(60)
                let student = pulledStudents[(w * 37 + k % 90 * 5) % 500]
                let asked = prepared.prefix(2 + k % 2).enumerated().map { index, question in
                    AskedQuestionInput(source: .prepared(question.id), result: results[(k + index) % results.count])
                }
                _ = try await session.recordDefense(
                    studentID: student.id, questions: asked, grade: k % 3 == 0 ? k % 10 + 1 : nil,
                    note: k % 4 == 0 ? "Needs more practice with error handling" : ""
                )
            }
        }
        return ReferenceDataSet(subject: subject, students: pulledStudents, works: pulledWorks)
    }
}
