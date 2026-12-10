import Foundation
import Synchronization
import Testing
@testable import MobileApp

/// A teacher's phone and spreadsheet: a session wired to an in-memory spreadsheet with an adjustable clock.
@MainActor
final class TestWorld {
    let sheets: InMemorySubjectSpreadsheet
    let store: any WorkingCopyStore
    var now: Date { didSet { clock.now = now } }
    private(set) var session: TeacherSession
    private let clock: Clock
    private let sleep: (Duration) async throws -> Void

    /// Mutable "today" that the session's closure reads, so it can be captured before `self` is initialised.
    private final class Clock {
        var now: Date
        init(now: Date) { self.now = now }
    }

    /// `sleep` is the session's wait between sync retries. By default it lasts until its task is cancelled (a year,
    /// longer than any test run), so a test that leaves changes pending never has a retry fire into the fake after it.
    init(sheets: InMemorySubjectSpreadsheet = InMemorySubjectSpreadsheet(), store: any WorkingCopyStore = InMemoryWorkingCopyStore(),
         today: String = "2026-09-15",
         sleep: @escaping (Duration) async throws -> Void = { _ in try await Task.sleep(for: .seconds(365 * 86_400)) }) throws {
        let start = Self.noonUTC(of: today)
        let clock = Clock(now: start)
        self.clock = clock
        self.sheets = sheets
        self.store = store
        self.now = start
        self.sleep = sleep
        self.session = try Self.makeSession(gateway: sheets, store: store, clock: clock, sleep: sleep)
    }

    func setToday(_ day: String) {
        now = Self.noonUTC(of: day)
    }

    /// Like quitting and reopening the app: waits for the last save to reach the store, then loads a new session from it.
    func restart() async throws {
        try await store.flush()
        session = try Self.makeSession(gateway: sheets, store: store, clock: clock, sleep: sleep)
    }

    /// A new empty directory inside the system's temporary directory.
    static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// The title of a Subject's service sheet in a spreadsheet the app created or a Subject connected since version 3:
    /// "<subject>-<Sheet>".
    func sheet(_ kind: SheetKind, of subject: String = "Web development") -> String {
        SpreadsheetConnection.title(of: kind, prefix: subject, style: .joined)
    }

    /// The title of a Group's sheet.
    func groupSheet(_ group: String, of subject: String = "Web development") -> String {
        GroupSheetLayout.title(subject: subject, group: group)
    }

    /// A Subject connected to a new spreadsheet, with the given rows added by the teacher and pulled.
    func connectedSubject(_ name: String = "Web development", students: [[String]] = [], works: [[String]] = [], questions: [[String]] = []) async throws -> (subject: Subject, spreadsheet: SpreadsheetID) {
        let subject = try session.createSubject(name: name)
        try await session.connectToNewSpreadsheet(subjectID: subject.id)
        let spreadsheet = try #require(session.subjects.first { $0.id == subject.id }?.connection?.spreadsheetID)
        for row in students { sheets.teacherAppendRow(row, sheet: sheet(.students, of: name), in: spreadsheet) }
        for row in works { sheets.teacherAppendRow(row, sheet: sheet(.works, of: name), in: spreadsheet) }
        for row in questions { sheets.teacherAppendRow(row, sheet: sheet(.questions, of: name), in: spreadsheet) }
        try await session.syncNow()
        return (subject, spreadsheet)
    }

    private static func makeSession(gateway: InMemorySubjectSpreadsheet, store: any WorkingCopyStore, clock: Clock,
                                    sleep: @escaping (Duration) async throws -> Void) throws -> TeacherSession {
        try TeacherSession(gateway: gateway, store: store, now: { clock.now }, timeZone: TimeZone(identifier: "UTC")!, sleep: sleep)
    }

    private static func noonUTC(of day: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: "\(day)T12:00:00Z")!
    }
}

/// The session's wait between sync retries, driven by hand: records every requested delay and suspends the caller
/// until `resume()`. A wait whose task is cancelled ends at once with `CancellationError`, inside the `cancel()` call.
final class ManualSleeper: Sendable {
    private struct State {
        var requested: [Duration] = []
        var waiting: (id: Int, continuation: CheckedContinuation<Void, any Error>)?
        var lastID = 0
        var cancelledWaits = 0
    }

    private let state = Mutex(State())

    /// Every delay asked for, in order.
    var requested: [Duration] { state.withLock { $0.requested } }
    /// A caller is suspended in `sleep(for:)`.
    var isWaiting: Bool { state.withLock { $0.waiting != nil } }
    /// Waits that ended because their task was cancelled, counted once the caller has seen the `CancellationError`.
    var cancelledWaits: Int { state.withLock { $0.cancelledWaits } }

    func sleep(for duration: Duration) async throws {
        let id = state.withLock { state in
            state.requested.append(duration)
            state.lastID += 1
            return state.lastID
        }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    // Checked under the lock, so a cancel that came first is not missed: its handler found nothing.
                    let isCancelled = state.withLock { state in
                        if Task.isCancelled { return true }
                        state.waiting = (id, continuation)
                        return false
                    }
                    if isCancelled { continuation.resume(throwing: CancellationError()) }
                }
            } onCancel: {
                take(id)?.resume(throwing: CancellationError())
            }
        } catch {
            state.withLock { $0.cancelledWaits += 1 }
            throw error
        }
    }

    /// Ends the current wait; does nothing when no caller waits.
    func resume() {
        let waiting = state.withLock { state in
            defer { state.waiting = nil }
            return state.waiting?.continuation
        }
        waiting?.resume()
    }

    private func take(_ id: Int) -> CheckedContinuation<Void, any Error>? {
        state.withLock { state in
            guard let waiting = state.waiting, waiting.id == id else { return nil }
            state.waiting = nil
            return waiting.continuation
        }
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
    /// are pulled from the spreadsheet; then, for every Work, 100 Defenses are recorded of 90 Students (10 of them
    /// twice) with the spreadsheet offline, so pushes fail fast and the Defenses stay pending. Leaves the spreadsheet
    /// offline.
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
            let prepared = session.preparedQuestions(subjectID: subject.id, workID: work.id)
            for k in 0..<100 {
                now = now.addingTimeInterval(60)
                let student = pulledStudents[(w * 37 + k % 90 * 5) % 500]
                let asked = prepared.prefix(2 + k % 2).enumerated().map { index, question in
                    AskedQuestionInput(source: .prepared(question.id), result: results[(k + index) % results.count])
                }
                _ = try await session.recordDefense(
                    subjectID: subject.id, workID: work.id, studentID: student.id, questions: asked, grade: k % 3 == 0 ? k % 10 + 1 : nil,
                    note: k % 4 == 0 ? "Needs more practice with error handling" : ""
                )
            }
        }
        await session.waitForPushes()
        return ReferenceDataSet(subject: subject, students: pulledStudents, works: pulledWorks)
    }

    /// The reference data set as `buildReferenceDataSet()` leaves it, made once per test process: the first call
    /// builds it and keeps the working copy, the spreadsheets, the data set and the clock. Each call returns a new
    /// world: `store` gets the working copy before the session loads it, the spreadsheets are a copy of the kept ones,
    /// offline, and the clock stands after the last Defense. What one test changes never reaches another.
    static func withReferenceDataSet(store: any WorkingCopyStore = InMemoryWorkingCopyStore()) async throws -> (world: TestWorld, data: ReferenceDataSet) {
        let built: BuiltReferenceDataSet
        if let kept = builtReferenceDataSet {
            built = kept
        } else {
            let builder = try TestWorld()
            let data = try await builder.buildReferenceDataSet()
            built = BuiltReferenceDataSet(copy: builder.session.copy, sheets: builder.sheets.copy(), data: data, now: builder.now)
            builtReferenceDataSet = built
        }
        store.save(built.copy)
        try await store.flush()
        let sheets = built.sheets.copy()
        sheets.isOffline = true
        let world = try TestWorld(sheets: sheets, store: store)
        world.now = built.now
        return (world, built.data)
    }

    /// What `withReferenceDataSet` keeps of the first build.
    private struct BuiltReferenceDataSet {
        let copy: WorkingCopy
        let sheets: InMemorySubjectSpreadsheet
        let data: ReferenceDataSet
        let now: Date
    }

    @MainActor private static var builtReferenceDataSet: BuiltReferenceDataSet?
}
