import Foundation

/// Writing the phone's pending changes (the outbox) to the Subject Spreadsheet, oldest first.
extension TeacherSession {
    /// The most operations one push run sends.
    static let maxRunLength = 200

    func hasPendingChanges(subjectID: UUID) -> Bool {
        pendingChangeCount(subjectID: subjectID) > 0
    }

    func pendingChangeCount(subjectID: UUID) -> Int {
        (try? subjectState(subjectID))?.outbox.count ?? 0
    }

    /// Applies `change` to the Subject, queues `operations` and saves, then starts pushing in the background and
    /// returns: the change's caller never waits for the network. A failed push does not fail the change: the changes
    /// stay pending, the failure shows as `lastSyncError` and as the Subject's `syncError`, and a retryable one starts
    /// the retries (TeacherSession+AutoSync.swift). A push that succeeds clears both. While automatic sync is off, no
    /// push starts: the changes stay pending until the teacher syncs.
    func commitAndPush(subjectID: UUID, _ operations: [OutboxOperation], _ change: (inout SubjectState) -> Void) {
        commit {
            let index = $0.indexOfSubject(subjectID)
            change(&$0.subjects[index])
            $0.subjects[index].outbox += operations
        }
        guard syncsAutomatically else { return }
        // The spreadsheet the change goes to: an outcome that ends after the Subject left it is not about the Subject.
        let connection = (try? subjectState(subjectID))?.subject.connection
        backgroundPushes.started()
        Task {
            var failure: (any Error)?
            do {
                try await push(subjectID: subjectID)
            } catch {
                // A stray cancellation is a failure that may go away. Defensive only: this task is never stored, so
                // nothing cancels it and `syncFailure` never returns nil here; were it cancelled, the push would stay
                // a `CancellationError`, which applies nothing.
                failure = Self.syncFailure(error) ?? CancellationError()
            }
            let outcome = PushOutcome(subjectID: subjectID, connection: connection, failure: failure)
            for outcome in backgroundPushes.ended(outcome) { applyPushOutcome(outcome) }
        }
    }

    #if DEBUG
    /// Returns when every push started by a change has ended, at once when none is running. For tests: the app
    /// itself never waits for a push.
    ///
    /// Returns as a change's caller did when changes awaited their push: the outcomes are applied, and a retry loop
    /// they start has not run yet. A task resumed from a wait reaches the main actor only after jobs queued in the
    /// meantime, the retry loop's among them, so pushes that end while a caller waits leave their outcomes for that
    /// caller to apply as it resumes (`BackgroundPushes`).
    func waitForPushes() async {
        for outcome in await backgroundPushes.waitForAll() { applyPushOutcome(outcome) }
    }
    #endif

    /// The outcome of a push after a change, nil `failure` for one that succeeded: it becomes `lastSyncError` and the
    /// Subject's sync error, and a retryable failure starts the retries. Applies nothing when the Subject was removed
    /// or connected elsewhere since the change, or when the push was cancelled (`failure` is a `CancellationError`
    /// only then: a stray one arrives as `.temporarilyUnavailable`, `syncFailure(_:)`). That last guard is defensive:
    /// nothing cancels a push started by a change (`commitAndPush`).
    private func applyPushOutcome(_ outcome: PushOutcome) {
        guard isSubject(outcome.subjectID, connectedTo: outcome.connection),
              !(outcome.failure is CancellationError) else { return }
        lastSyncError = outcome.failure
        setSyncError(outcome.failure, subjectID: outcome.subjectID, syncedConnection: outcome.connection)
        if let failure = outcome.failure, Self.isRetryable(failure) { startRetrying() }
    }

    /// Pushes one Subject's outbox once no other sync is running.
    func push(subjectID: UUID) async throws {
        try await syncGate.run { try await pushOutbox(subjectID: subjectID) }
    }

    /// Pushes the outbox in runs until it is empty or a run fails; a run leaves the outbox only after its batch
    /// succeeded, and only while it is still at the front. Works on the live working copy, so changes made meanwhile
    /// are kept (and pushed by this loop too). Call only while holding `syncGate`.
    ///
    /// One `GroupSheets` serves the whole push: it reads each Group sheet at most once, and a failed batch ends the
    /// push and the module with it (ruling 7). One index of the Defenses serves its Work cells, made again only after
    /// a Defense changed. After each run, the Subject keeps the Group sheets its last layout left with Students.
    func pushOutbox(subjectID: UUID) async throws {
        var groupSheets: GroupSheets?
        var defenses = StudentWorkIndex()
        while let (connection, candidates) = nextRun(subjectID) {
            let run = try await pushRun(candidates, groupSheets: &groupSheets, index: &defenses, subjectID: subjectID, connection: connection)
            let titles = groupSheets.flatMap { $0.connection == connection ? $0.sheetTitles : nil }
            // Saved with the next change or on the way to the background: lost in a crash, the run is pushed again,
            // which writes the same rows and cells by ID, and lays out the Group sheets the older titles call for.
            commit(savingLater: true) { copy in
                guard let index = copy.subjects.firstIndex(where: { $0.subject.id == subjectID }) else { return }
                if let titles, copy.subjects[index].subject.connection == connection {
                    copy.subjects[index].groupSheetTitles = titles
                }
                guard copy.subjects[index].outbox.starts(with: run) else { return }
                copy.subjects[index].outbox.removeFirst(run.count)
            }
        }
    }

    /// The first `maxRunLength` operations of the outbox.
    private func nextRun(_ subjectID: UUID) -> (connection: SpreadsheetConnection, candidates: [OutboxOperation])? {
        guard let state = try? subjectState(subjectID),
              let connection = state.subject.connection,
              !state.outbox.isEmpty else { return nil }
        return (connection, Array(state.outbox.prefix(Self.maxRunLength)))
    }

    /// Sends the longest prefix of `candidates` that can be built as one batch and returns that prefix. Throws when
    /// not even the first operation can be built.
    ///
    /// When Students, Works or Work cells are among the candidates, the batch opens with the Group sheets' layout
    /// for the lists on the phone now (ruling 12), and the Group sheets it needs are added first; `groupSheets` is
    /// made the first time, and again when the Subject is now connected elsewhere. Then each ID-keyed sheet's ID
    /// column is read once, and the operations' changes follow in outbox order.
    private func pushRun(_ candidates: [OutboxOperation], groupSheets: inout GroupSheets?, index: inout StudentWorkIndex,
                         subjectID: UUID, connection: SpreadsheetConnection) async throws -> [OutboxOperation] {
        var changes: [SheetChange] = []
        var newSheets: [NewSheet] = []
        if candidates.contains(where: \.needsGroupSheetLayout) {
            var sheets = groupSheets.flatMap { $0.connection == connection ? $0 : nil }
                ?? self.groupSheets(subjectID: subjectID, connection: connection)
            let layout = try await sheets.layOutChanges(index: &index)
            changes = layout.changes
            newSheets = layout.newSheets
            groupSheets = sheets
        }
        var plans: [SheetKind: IDColumnPlan] = [:]
        let sheets = SheetKind.allCases
            .filter { kind in candidates.contains { $0.sheet == kind } }
            .map { IDKeyedSheet($0, in: connection) }
        if !sheets.isEmpty {
            let columns = try await gateway.readColumn(0, sheets: sheets.map(\.title), in: connection.spreadsheetID)
            for (sheet, idColumn) in zip(sheets, columns) {
                plans[sheet.kind] = IDColumnPlan(sheet, idColumn: idColumn)
            }
        }
        // Taken after the reads, so the rows and cells hold what is on the phone now.
        let state = try subjectState(subjectID)
        // Every Work cell of the run reads its Defenses from the push's index, asked for only when there is such a
        // cell.
        let isRefreshing = candidates.contains { if case .refreshSummaryCell = $0 { true } else { false } }
        let defenses = isRefreshing ? index.defenses(state.defenses) : [:]
        var built = 0
        // A refresh writes the cell from this one snapshot, so the first of each (Student, Work) is enough.
        var refreshed = Set<[UUID]>()
        for operation in candidates {
            do {
                if case .refreshSummaryCell(let studentID, let workID) = operation, !refreshed.insert([studentID, workID]).inserted {
                    built += 1
                    continue
                }
                changes += try self.changes(for: operation, in: state, defenses: defenses, plans: &plans, groupSheets: &groupSheets)
            } catch {
                if built == 0 { throw error }
                break
            }
            built += 1
        }
        try await gateway.addSheets(newSheets, in: connection.spreadsheetID)
        if !changes.isEmpty { try await gateway.batchUpdate(changes, in: connection.spreadsheetID) }
        return Array(candidates.prefix(built))
    }

    /// The changes that write `operation` as the item is on the phone now. An upsert whose item is no longer on the
    /// phone gives none, which drops it. A Journal upsert whose row cannot be built throws instead. `defenses` holds
    /// `state.defenses` by Student and Work; a Work cell needs it.
    private func changes(for operation: OutboxOperation, in state: SubjectState, defenses: [StudentWork: [Defense]],
                         plans: inout [SheetKind: IDColumnPlan], groupSheets: inout GroupSheets?) throws -> [SheetChange] {
        func row(_ write: RowWrite?) -> [SheetChange] {
            write.map { plans[operation.sheet!]!.changes(for: $0) } ?? []
        }
        switch operation {
        case .upsertStudent(let id):
            return row(state.students.first { $0.id == id }.map { .upsert(id: id, cells: StudentsSheet.cells($0)) })
        case .upsertWork(let id):
            return row(state.works.first { $0.id == id }.map { .upsert(id: id, cells: WorksSheet.cells($0)) })
        case .upsertQuestion(let id):
            return row(state.questions.first { $0.id == id }.map { .upsert(id: id, cells: QuestionsSheet.cells($0)) })
        case .deleteStudent(let id), .deleteQuestion(let id), .deleteJournal(let id):
            // A removed Student's Group sheet row went with the run's layout, which follows the Students on the phone.
            return row(.delete(id: id))
        case .upsertJournal(let id):
            guard let defense = state.defenses.first(where: { $0.id == id }) else { return [] }
            // The Defense is still on the phone: its row must reach the Journal, so the operation stays pending.
            guard let cells = journalRow(defenseID: id, in: state) else {
                throw state.works.contains { $0.id == defense.workID } ? TeacherSessionError.unknownStudent : TeacherSessionError.unknownWork
            }
            return row(.upsert(id: id, cells: cells))
        case .refreshSummaryCell(let studentID, let workID):
            // The run laid the Group sheets out first, since this operation needs it; with no models it cannot be planned.
            guard groupSheets != nil else { throw TeacherSessionError.notConnected }
            return try groupSheets!.cellChanges(studentID: studentID, workID: workID, in: state, defenses: defenses)
        }
    }
}

/// How a push started by a change ended: `connection` is the Subject's right after the change, `failure` nil for a
/// push that succeeded.
struct PushOutcome {
    let subjectID: UUID
    let connection: SpreadsheetConnection?
    let failure: (any Error)?
}

/// The pushes started by changes (`commitAndPush`) that have not ended yet, and the callers waiting for them all
/// (`waitForPushes()`). Outcomes are applied in the order the pushes ended: at once while nobody waits, otherwise by
/// the caller that waited, as it resumes.
final class BackgroundPushes {
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Outcomes of pushes that ended while a caller waited, or after a waiter was resumed but before it ran, in the
    /// order they ended; that waiter takes them.
    private var unapplied: [PushOutcome] = []

    /// Callers suspended in `waitForAll()`.
    var waiterCount: Int { waiters.count }

    func started() {
        running += 1
    }

    /// The outcomes to apply now, in order: the push's own while nobody waits, none while a caller waits or earlier
    /// outcomes still wait to be applied. Resumes the waiting callers once the last running push has ended.
    func ended(_ outcome: PushOutcome) -> [PushOutcome] {
        running -= 1
        guard !waiters.isEmpty || !unapplied.isEmpty else { return [outcome] }
        unapplied.append(outcome)
        if running == 0 {
            for waiter in waiters { waiter.resume() }
            waiters = []
        }
        return []
    }

    /// Returns once no push is running (at once when none is), with the outcomes left to apply, in order.
    func waitForAll() async -> [PushOutcome] {
        if running > 0 {
            await withCheckedContinuation { waiters.append($0) }
        }
        defer { unapplied = [] }
        return unapplied
    }
}

extension OutboxOperation {
    /// The service sheet the operation writes to; nil for a Work cell, which is on the Student's Group sheet (the
    /// case keeps its old name, which saved outboxes hold).
    var sheet: SheetKind? {
        switch self {
        case .upsertStudent, .deleteStudent: .students
        case .upsertWork: .works
        case .upsertQuestion, .deleteQuestion: .questions
        case .upsertJournal, .deleteJournal: .journal
        case .refreshSummaryCell: nil
        }
    }

    /// Operations that need the Group sheets laid out for the current lists before they are pushed.
    var needsGroupSheetLayout: Bool {
        switch self {
        case .upsertStudent, .deleteStudent, .upsertWork, .refreshSummaryCell: true
        case .upsertQuestion, .deleteQuestion, .upsertJournal, .deleteJournal: false
        }
    }
}
