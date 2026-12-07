import Foundation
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

    private static func makeSession(gateway: InMemorySubjectSpreadsheet, store: any WorkingCopyStore, clock: Clock) throws -> TeacherSession {
        try TeacherSession(gateway: gateway, store: store, now: { clock.now }, timeZone: TimeZone(identifier: "UTC")!)
    }

    private static func noonUTC(of day: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: "\(day)T12:00:00Z")!
    }
}
