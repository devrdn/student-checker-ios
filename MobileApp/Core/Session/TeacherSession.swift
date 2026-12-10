import Foundation
import Observation

enum TeacherSessionError: Error, Equatable {
    case emptyName, duplicateSubjectName, unknownSubject, notConnected, alreadyConnected,
         secondIndividualWork, unknownWork, unknownStudent, unknownQuestion, unknownDefense,
         invalidGrade, invalidScore, emptyQuestion
    /// The header rows of the Group sheet of this title were moved or removed by hand, or the teacher's own sheet has
    /// its title; the app writes nothing into it until they are back.
    case sheetLayoutDamaged(String)
    /// Removing the Subject would lose changes that have not reached its spreadsheet yet.
    case hasPendingChanges
    /// Removing the Student would stall the changes about them that have not reached the spreadsheet yet: their
    /// Journal rows are written from the listed Student.
    case studentHasPendingChanges
    /// A Student needs a Group: the roster is grouped by it.
    case emptyGroup
}

/// Which Subjects a sync pulls. A pull runs only once nothing is left pending (it never overwrites a change). A pull
/// the app makes on its own is skipped in Low Data Mode (`DeferrableRequest`); pushes always go.
enum PullPolicy {
    /// The teacher asked for the data: Sync, pull to refresh, connecting, and `requestSync()` (a sign-in, the switch
    /// turned on). Every Subject, over any network, Low Data Mode included.
    case onDemand
    /// The app on its own, on coming to the foreground, when the network returns, or retrying after a wait: only a
    /// Subject that had changes pending, whose last sync failed, or whose last pull is `pullInterval` old.
    case automaticWhenDue
}

/// How a sync of one Subject that did not fail ended.
enum SubjectSyncOutcome {
    /// Its changes were pushed, and its lists pulled when the sync called for it.
    case synced
    /// Its changes were pushed, but its pull waited out Low Data Mode and sent nothing: the sync learnt nothing about
    /// an earlier failure the teacher must fix, which stays the Subject's `syncError` (`refreshSubject(_:pulling:)`).
    case pullDeferred
}

/// The one entry point the UI (and the tests) use: the teacher's Subjects, their lists and Defenses.
@Observable
final class TeacherSession {
    let gateway: any SubjectSpreadsheetGateway
    private let store: any WorkingCopyStore
    let now: () -> Date
    let timeZone: TimeZone
    private(set) var copy: WorkingCopy
    /// Lets one push or pull run at a time.
    let syncGate = SyncGate()
    /// Each Subject's Students as last sorted by surname, so search does not sort them again on every keystroke.
    @ObservationIgnored private var studentsBySurname: [UUID: (unsorted: [Student], sorted: [Student])] = [:]
    /// The failure that stopped the last sync, or nil after a sync that succeeded. Set only by the sync loop, by
    /// `syncNow()` and by the push after a change (TeacherSession+AutoSync.swift, Push.swift). A cancelled sync leaves
    /// it as it was, and so does the failure of a Subject removed, or no longer connected to the spreadsheet the sync
    /// or push worked on.
    var lastSyncError: (any Error)?
    /// Each Subject's sync failure: that of its last push or sync, removed after one that succeeded and when the
    /// Subject is disconnected or removed. Set only through `setSyncError(_:subjectID:syncedConnection:)`, by
    /// `refreshSubject(_:)` (the sync loop, `syncNow()`, pull to refresh, connecting) and by the push after a change
    /// (Push.swift).
    private(set) var subjectSyncErrors: [UUID: any Error] = [:]
    /// Each Subject's rows of the Questions sheet that its last pull could not use, in sheet order (Pull.swift). Kept
    /// only in memory; removed when the Subject is disconnected or removed.
    private(set) var skippedQuestionRowsBySubject: [UUID: [SkippedQuestionRow]] = [:]
    /// The pushes started by changes that have not ended yet (Push.swift).
    let backgroundPushes = BackgroundPushes()
    /// Waits between sync retries; throws when its task is cancelled.
    let sleep: (Duration) async throws -> Void
    /// The sync loop's bookkeeping (TeacherSession+AutoSync.swift).
    @ObservationIgnored var syncLoop = SyncLoop()
    /// The working copy holds a change the store has not been handed yet (`commit(savingLater:)`).
    @ObservationIgnored private var hasUnsavedChanges = false
    /// When each Subject's lists were last pulled in full, since the app started (Pull.swift).
    @ObservationIgnored var lastPulls: [UUID: Date] = [:]
    /// How old a Subject's last pull must be before the app pulls it again on its own (`PullPolicy.automaticWhenDue`).
    static let pullInterval: TimeInterval = 5 * 60

    init(gateway: any SubjectSpreadsheetGateway, store: any WorkingCopyStore, now: @escaping () -> Date = Date.init, timeZone: TimeZone = .current,
         sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) throws {
        self.gateway = gateway
        self.store = store
        self.now = now
        self.timeZone = timeZone
        self.sleep = sleep
        self.copy = try store.load() ?? WorkingCopy()
    }

    /// In creation order.
    var subjects: [Subject] { copy.subjects.map(\.subject) }

    @discardableResult
    func createSubject(name: String) throws -> Subject {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw TeacherSessionError.emptyName }
        guard !copy.subjects.contains(where: { $0.subject.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw TeacherSessionError.duplicateSubjectName
        }
        let subject = Subject(id: UUID(), name: name, connection: nil)
        commit { $0.subjects.append(SubjectState(subject: subject)) }
        return subject
    }

    /// Creates a spreadsheet titled with the Subject's name. It opens on the Subject's visible "<Subject>-No Group"
    /// sheet, followed by its four service sheets, "<Subject>-<Sheet>" and hidden (Sheets refuses a spreadsheet with
    /// no visible sheet). Its other Group sheets come with its Students.
    func connectToNewSpreadsheet(subjectID: UUID) async throws {
        let subject = try disconnectedSubject(subjectID)
        var connection = SpreadsheetConnection(spreadsheetID: SpreadsheetID(rawValue: ""), sheetPrefix: subject.name, titleStyle: .joined)
        let noGroup = GroupSheetLayout.newSheet(title: connection.groupSheetTitle(subject: subject.name, group: ""))
        let serviceSheets = SheetKind.allCases.map { $0.newSheet(prefix: connection.sheetPrefix, style: connection.titleStyle) }
        connection.spreadsheetID = try await gateway.createSpreadsheet(title: subject.name, sheets: [noGroup] + serviceSheets)
        try await connect(subject, to: connection)
    }

    /// Connects the Subject to a spreadsheet the teacher already has, reusing the first set of its service sheets that
    /// applies:
    /// 1. "<Subject>-<Sheet>", all four: those of a Subject connected since version 3.
    /// 2. The four unprefixed "<Sheet>", only when they are this Subject's: the spreadsheet is titled with the Subject's
    ///    name (an older app created it for a Subject of that name) and no other Subject on the phone uses them.
    /// 3. "<Subject> - <Sheet>", all four: those an older app added to a shared spreadsheet.
    /// 4. Otherwise "<Subject>-<Sheet>": the missing ones are added hidden.
    /// Titles are compared ignoring case, as Sheets compares them; the Subject's name is taken as the spreadsheet
    /// spells it.
    func connectToExistingSpreadsheet(subjectID: UUID, spreadsheetID: SpreadsheetID) async throws {
        let subject = try disconnectedSubject(subjectID)
        let info = try await gateway.info(of: spreadsheetID)

        /// The connection whose four service sheets all exist, its prefix spelled as in the spreadsheet; nil when one
        /// is missing.
        func existing(prefix: String?, style: SheetTitleStyle) -> SpreadsheetConnection? {
            var titles: [SheetKind: String] = [:]
            for kind in SheetKind.allCases {
                let wanted = SpreadsheetConnection.title(of: kind, prefix: prefix, style: style).lowercased()
                guard let found = info.sheetTitles.first(where: { $0.lowercased() == wanted }) else { return nil }
                titles[kind] = found
            }
            let suffix = SpreadsheetConnection.title(of: .students, prefix: "", style: style)
            let spelled = prefix.map { _ in String(titles[.students]!.dropLast(suffix.count)) }
            return SpreadsheetConnection(spreadsheetID: spreadsheetID, sheetPrefix: spelled, titleStyle: style)
        }

        let isTitledForSubject = info.title.caseInsensitiveCompare(subject.name) == .orderedSame
        let unprefixed = existing(prefix: nil, style: .spaced).flatMap { unprefixed in
            let isTaken = copy.subjects.contains { $0.subject.id != subject.id && $0.subject.connection == unprefixed }
            return isTitledForSubject && !isTaken ? unprefixed : nil
        }
        let connection = existing(prefix: subject.name, style: .joined)
            ?? unprefixed
            ?? existing(prefix: subject.name, style: .spaced)
            ?? SpreadsheetConnection(spreadsheetID: spreadsheetID, sheetPrefix: subject.name, titleStyle: .joined)
        try await connect(subject, to: connection)
    }

    /// Keeps the spreadsheet and its sheets; only the phone forgets the connection, its Group sheets, and the Subject's
    /// sync failure with it.
    func disconnect(subjectID: UUID) throws {
        _ = try subjectState(subjectID)
        commit {
            let index = $0.indexOfSubject(subjectID)
            $0.subjects[index].subject.connection = nil
            $0.subjects[index].groupSheetTitles = []
        }
        setSyncError(nil, subjectID: subjectID)
        setSkippedQuestionRows([], subjectID: subjectID)
    }

    /// Deletes the Subject's lists, Defenses and pending changes from the phone; its spreadsheet stays as it is.
    /// Refuses while changes are pending unless the teacher agreed to lose them.
    func removeSubject(subjectID: UUID, discardingPendingChanges: Bool = false) throws {
        let state = try subjectState(subjectID)
        guard state.outbox.isEmpty || discardingPendingChanges else { throw TeacherSessionError.hasPendingChanges }
        commit { $0.subjects.removeAll { $0.subject.id == subjectID } }
        studentsBySurname[subjectID] = nil
        lastPulls[subjectID] = nil
        setSyncError(nil, subjectID: subjectID)
        setSkippedQuestionRows([], subjectID: subjectID)
        // Nothing is left to sync; a later request (a new Subject, a connect) starts the loop again. This runs on the
        // main actor outside the sync gate and only cancels, so it never waits on it.
        if copy.subjects.isEmpty { stopSyncing() }
    }

    func spreadsheetURL(subjectID: UUID) -> URL? {
        guard let connection = copy.subjects.first(where: { $0.subject.id == subjectID })?.subject.connection else { return nil }
        return gateway.url(of: connection.spreadsheetID)
    }

    /// Syncs every connected Subject. Goes on with the other Subjects when one fails, then rethrows the first failure.
    /// Updates `lastSyncError` as the sync loop does. When cancelled, throws `CancellationError` and leaves
    /// `lastSyncError` as it was.
    func syncNow() async throws {
        let pass = try await syncEverySubject(pulling: .onDemand)
        lastSyncError = Self.shownFailure(of: pass.standingFailures)
        if let firstFailure = pass.failures.first { throw firstFailure }
    }

    /// What one sync of every Subject ended with.
    struct SyncPass {
        /// Every failure of this sync, in Subject order, except those of Subjects removed or connected elsewhere
        /// meanwhile.
        var failures: [any Error] = []
        /// The failure each Subject is left with, in Subject order: its failure in this sync, or the one the teacher
        /// must fix that it kept because its pull waited out Low Data Mode (`SubjectSyncOutcome.pullDeferred`). What
        /// `lastSyncError` shows.
        var standingFailures: [any Error] = []
    }

    /// Syncs every connected Subject, going on with the other Subjects when one fails, and keeps each Subject's
    /// outcome as its `syncError` (`refreshSubject(_:)`). Stops once the task is cancelled and throws
    /// `CancellationError` instead; a stray `CancellationError` of one Subject is that Subject's transient failure
    /// (`syncFailure(_:)`).
    func syncEverySubject(pulling pulls: PullPolicy) async throws(CancellationError) -> SyncPass {
        var pass = SyncPass()
        for subjectID in copy.subjects.map(\.subject.id) {
            guard !Task.isCancelled else { throw CancellationError() }
            let connection = (try? subjectState(subjectID))?.subject.connection
            do {
                if try await refreshSubject(subjectID, pulling: pulls) == .pullDeferred, let kept = syncError(subjectID: subjectID) {
                    pass.standingFailures.append(kept)
                }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if isSubject(subjectID, connectedTo: connection) {
                    pass.failures.append(error)
                    pass.standingFailures.append(error)
                }
            }
        }
        return pass
    }

    /// The failure of the Subject's last push or sync, or nil after one that succeeded (and before any).
    func syncError(subjectID: UUID) -> (any Error)? {
        subjectSyncErrors[subjectID]
    }

    /// Keeps `error` as the Subject's sync failure, or forgets it when nil. A failure is kept only while the Subject
    /// is on the phone and still connected to `syncedConnection`, the spreadsheet the failed sync or push worked on,
    /// so one that ends after its Subject was removed, disconnected or connected elsewhere leaves nothing behind.
    func setSyncError(_ error: (any Error)?, subjectID: UUID, syncedConnection: SpreadsheetConnection? = nil) {
        if let error {
            guard isSubject(subjectID, connectedTo: syncedConnection) else { return }
            subjectSyncErrors[subjectID] = error
        } else if subjectSyncErrors[subjectID] != nil {
            // Checked first, so a success with nothing to clear does not count as a change for observers.
            subjectSyncErrors[subjectID] = nil
        }
    }

    /// The rows of the Subject's Questions sheet that its last pull could not use, in sheet order; none before any
    /// pull, after a disconnect and once the Subject is removed.
    func skippedQuestionRows(subjectID: UUID) -> [SkippedQuestionRow] {
        skippedQuestionRowsBySubject[subjectID] ?? []
    }

    /// Keeps `rows` as the Subject's skipped question rows; set by a pull when it replaces the lists.
    func setSkippedQuestionRows(_ rows: [SkippedQuestionRow], subjectID: UUID) {
        // Checked first, so a pull that found the same rows does not count as a change for observers.
        guard skippedQuestionRows(subjectID: subjectID) != rows else { return }
        skippedQuestionRowsBySubject[subjectID] = rows.isEmpty ? nil : rows
    }

    /// The Subject is on the phone and connected to `connection`, or not connected when it is nil.
    func isSubject(_ subjectID: UUID, connectedTo connection: SpreadsheetConnection?) -> Bool {
        guard let state = try? subjectState(subjectID) else { return false }
        return state.subject.connection == connection
    }

    /// Syncs one Subject (pull to refresh, connecting) and keeps the outcome as its `syncError`; throws a failure as
    /// `syncFailure(_:)` gives it, so a stray `CancellationError` is stored and thrown as `.temporarilyUnavailable`.
    /// A cancelled sync rethrows its error untouched and leaves the `syncError` as it was. A sync whose pull waited out
    /// Low Data Mode keeps a failure the teacher must fix (a missing sheet, refused access), which it learnt nothing
    /// about, and clears one that goes away by itself: iOS reported a network, so "Offline" no longer holds. Waits for
    /// the sync gate, so it must never run inside work the gate already runs.
    @discardableResult
    func refreshSubject(_ subjectID: UUID, pulling pulls: PullPolicy = .onDemand) async throws -> SubjectSyncOutcome {
        let connection = (try? subjectState(subjectID))?.subject.connection
        do {
            let outcome = try await syncSubject(subjectID, pulling: pulls)
            if outcome == .synced || syncError(subjectID: subjectID).map(Self.isRetryable) == true {
                setSyncError(nil, subjectID: subjectID)
            }
            return outcome
        } catch {
            guard let failure = Self.syncFailure(error) else { throw error }
            setSyncError(failure, subjectID: subjectID, syncedConnection: connection)
            throw failure
        }
    }

    /// Once no other sync is running: pushes the Subject's pending changes, then pulls its lists if nothing is
    /// left pending and `pulls` calls for it. A due pull the app makes on its own waits out Low Data Mode: it sends
    /// nothing then, and is no failure (`SubjectSyncOutcome.pullDeferred`). Does nothing for a Subject that is not
    /// connected.
    @discardableResult
    func syncSubject(_ subjectID: UUID, pulling pulls: PullPolicy = .onDemand) async throws -> SubjectSyncOutcome {
        try await syncGate.run {
            guard let state = try? subjectState(subjectID), state.subject.connection != nil else { return .synced }
            // Decided before the push: pending changes are work the Subject brings, even once they are pushed.
            let isPullDue = pulls != .automaticWhenDue || !state.outbox.isEmpty || syncError(subjectID: subjectID) != nil
                || isLastPullOld(subjectID)
            try await pushOutbox(subjectID: subjectID)
            guard isPullDue, (try? subjectState(subjectID))?.outbox.isEmpty == true else { return .synced }
            guard pulls != .onDemand else {
                try await pullLists(subjectID: subjectID)
                return .synced
            }
            do {
                try await DeferrableRequest.isDeferrable.withValue(true) { try await pullLists(subjectID: subjectID) }
                return .synced
            } catch is DeferredInLowDataMode {
                // The lists wait for the teacher's Sync, or for a due pull on a network without Low Data Mode.
                return .pullDeferred
            }
        }
    }

    /// The Subject has not been pulled for `pullInterval`, or never since the app started (or the clock went back).
    private func isLastPullOld(_ subjectID: UUID) -> Bool {
        guard let lastPull = lastPulls[subjectID] else { return true }
        return !(0..<Self.pullInterval).contains(now().timeIntervalSince(lastPull))
    }

    // MARK: Connecting

    private func connect(_ subject: Subject, to connection: SpreadsheetConnection) async throws {
        try await ensureSheets(of: connection)
        // Another call may have connected the Subject while the gateway was busy.
        _ = try disconnectedSubject(subject.id)
        commit {
            let index = $0.indexOfSubject(subject.id)
            $0.subjects[index].subject.connection = connection
            // The Group sheets of another spreadsheet are none of this one's.
            $0.subjects[index].groupSheetTitles = []
        }
        // Changes made before a disconnect are still pending: they go to this spreadsheet before the pull.
        try await refreshSubject(subject.id)
    }

    /// Adds the connection's missing service sheets, in its own style: hidden for `.joined`. A title that exists in
    /// another case counts as there, as Sheets would refuse to add it.
    private func ensureSheets(of connection: SpreadsheetConnection) async throws {
        let existing = Set(try await gateway.info(of: connection.spreadsheetID).sheetTitles.map { $0.lowercased() })
        let missing = SheetKind.allCases.map { $0.newSheet(prefix: connection.sheetPrefix, style: connection.titleStyle) }
            .filter { !existing.contains($0.title.lowercased()) }
        try await gateway.addSheets(missing, in: connection.spreadsheetID)
    }

    /// The Subject's Students by surname; sorted again only when they changed.
    func students(subjectID: UUID) -> [Student] {
        guard let students = (try? subjectState(subjectID))?.students else { return [] }
        return sortedBySurname(students, subjectID: subjectID)
    }

    /// `students`, a list of the Subject's Students, by surname: the last sort for the Subject when it was of the same
    /// list, otherwise sorted now and kept as the Subject's (a push and a pull lay out the Group sheets from it too).
    func sortedBySurname(_ students: [Student], subjectID: UUID) -> [Student] {
        if let cached = studentsBySurname[subjectID], cached.unsorted == students { return cached.sorted }
        let sorted = students.sortedBySurname()
        studentsBySurname[subjectID] = (students, sorted)
        return sorted
    }

    /// Students whose name contains every word of the query; the selected Subgroup (or Group) comes first.
    func searchStudents(subjectID: UUID, query: String, group: String?, subgroup: String?) -> [Student] {
        students(subjectID: subjectID).searched(query: query, group: group, subgroup: subgroup)
    }

    // MARK: Lookup and persistence

    func subjectState(_ id: UUID) throws -> SubjectState {
        guard let state = copy.subjects.first(where: { $0.subject.id == id }) else { throw TeacherSessionError.unknownSubject }
        return state
    }

    private func disconnectedSubject(_ id: UUID) throws -> Subject {
        let subject = try subjectState(id).subject
        guard subject.connection == nil else { throw TeacherSessionError.alreadyConnected }
        return subject
    }

    /// Applies `change` to the working copy and hands the result to the store, which saves it in the background. A
    /// change that leaves the copy as it was (a pull that found nothing new) changes and saves nothing.
    ///
    /// With `savingLater`, the result waits for the next save, or for the move to the background
    /// (`saveDeferredChanges()`). Only for a change whose loss in a crash costs nothing but repeated work: removing
    /// pushed operations from the outbox, which the next push then sends again, and every push writes by ID, so a
    /// second time changes nothing.
    func commit(savingLater: Bool = false, _ change: (inout WorkingCopy) -> Void) {
        var updated = copy
        change(&updated)
        guard updated != copy else { return }
        copy = updated
        if savingLater {
            hasUnsavedChanges = true
        } else {
            store.save(updated)
            hasUnsavedChanges = false
        }
    }

    /// Hands the store the changes `commit(savingLater:)` put off, if any.
    func saveDeferredChanges() {
        guard hasUnsavedChanges else { return }
        store.save(copy)
        hasUnsavedChanges = false
    }
}

extension WorkingCopy {
    func indexOfSubject(_ id: UUID) -> Int {
        subjects.firstIndex { $0.subject.id == id }!
    }
}
