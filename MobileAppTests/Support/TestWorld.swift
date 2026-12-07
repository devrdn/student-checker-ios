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

    func restart() throws {
        session = try Self.makeSession(gateway: sheets, store: store, clock: clock)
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
