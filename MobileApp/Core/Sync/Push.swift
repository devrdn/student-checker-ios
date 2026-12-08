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

    /// Applies `change` to the Subject, queues `operations` and saves, then tries to push. A failed push does not
    /// fail the change: the changes stay pending, the failure shows as `lastSyncError`, and a retryable one starts
    /// the retries (TeacherSession+AutoSync.swift). A push that succeeds clears `lastSyncError`.
    func commitAndPush(subjectID: UUID, _ operations: [OutboxOperation], _ change: (inout SubjectState) -> Void) async {
        commit {
            let index = $0.indexOfSubject(subjectID)
            change(&$0.subjects[index])
            $0.subjects[index].outbox += operations
        }
        do {
            try await push(subjectID: subjectID)
            lastSyncError = nil
        } catch {
            lastSyncError = error
            if Self.isRetryable(error) { startRetrying() }
        }
    }

    /// Pushes one Subject's outbox once no other sync is running.
    func push(subjectID: UUID) async throws {
        try await syncGate.run { try await pushOutbox(subjectID: subjectID) }
    }

    /// Pushes the outbox in runs until it is empty or a run fails; a run leaves the outbox only after its batch
    /// succeeded, and only while it is still at the front. Works on the live working copy, so changes made meanwhile
    /// are kept (and pushed by this loop too). Call only while holding `syncGate`.
    ///
    /// One `SummarySheet` serves the whole push: it reads the Summary at most once, and a failed batch ends the push
    /// and the module with it (ruling 7).
    func pushOutbox(subjectID: UUID) async throws {
        var summary: SummarySheet?
        while let (connection, candidates) = nextRun(subjectID) {
            let run = try await pushRun(candidates, summary: &summary, subjectID: subjectID, connection: connection)
            commit { copy in
                guard let index = copy.subjects.firstIndex(where: { $0.subject.id == subjectID }),
                      copy.subjects[index].outbox.starts(with: run) else { return }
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
    /// When Students, Works or Summary cells are among the candidates, the batch opens with the Summary's layout
    /// for the lists on the phone now (ruling 12); `summary` is made the first time, and again when the Subject is
    /// now connected elsewhere. Then each ID-keyed sheet's ID column is read once, and the operations' changes follow
    /// in outbox order.
    private func pushRun(_ candidates: [OutboxOperation], summary: inout SummarySheet?, subjectID: UUID,
                         connection: SpreadsheetConnection) async throws -> [OutboxOperation] {
        var changes: [SheetChange] = []
        if candidates.contains(where: \.needsSummaryLayout) {
            var sheet = summary.flatMap { $0.connection == connection ? $0 : nil }
                ?? summarySheet(subjectID: subjectID, connection: connection)
            changes = try await sheet.layOutChanges()
            summary = sheet
        }
        var plans: [SheetKind: IDColumnPlan] = [:]
        let sheets = SheetKind.allCases
            .filter { kind in kind != .summary && candidates.contains { $0.sheet == kind } }
            .map { IDKeyedSheet($0, in: connection) }
        if !sheets.isEmpty {
            let columns = try await gateway.readColumn(0, sheets: sheets.map(\.title), in: connection.spreadsheetID)
            for (sheet, idColumn) in zip(sheets, columns) {
                plans[sheet.kind] = IDColumnPlan(sheet, idColumn: idColumn)
            }
        }
        // Taken after the reads, so the rows and cells hold what is on the phone now.
        let state = try subjectState(subjectID)
        var built = 0
        // A refresh writes the cell from this one snapshot, so the first of each (Student, Work) is enough.
        var refreshed = Set<[UUID]>()
        for operation in candidates {
            do {
                if case .refreshSummaryCell(let studentID, let workID) = operation, !refreshed.insert([studentID, workID]).inserted {
                    built += 1
                    continue
                }
                changes += try self.changes(for: operation, in: state, plans: &plans, summary: &summary)
            } catch {
                if built == 0 { throw error }
                break
            }
            built += 1
        }
        if !changes.isEmpty { try await gateway.batchUpdate(changes, in: connection.spreadsheetID) }
        return Array(candidates.prefix(built))
    }

    /// The changes that write `operation` as the item is on the phone now. An upsert whose item is no longer on the
    /// phone gives none, which drops it. A Journal upsert whose row cannot be built throws instead.
    private func changes(for operation: OutboxOperation, in state: SubjectState, plans: inout [SheetKind: IDColumnPlan],
                         summary: inout SummarySheet?) throws -> [SheetChange] {
        func row(_ write: RowWrite?) -> [SheetChange] {
            write.map { plans[operation.sheet]!.changes(for: $0) } ?? []
        }
        switch operation {
        case .upsertStudent(let id):
            return row(state.students.first { $0.id == id }.map { .upsert(id: id, cells: StudentsSheet.cells($0)) })
        case .upsertWork(let id):
            return row(state.works.first { $0.id == id }.map { .upsert(id: id, cells: WorksSheet.cells($0)) })
        case .upsertQuestion(let id):
            return row(state.questions.first { $0.id == id }.map { .upsert(id: id, cells: QuestionsSheet.cells($0)) })
        case .deleteQuestion(let id), .deleteJournal(let id):
            return row(.delete(id: id))
        case .upsertJournal(let id):
            guard let defense = state.defenses.first(where: { $0.id == id }) else { return [] }
            // The Defense is still on the phone: its row must reach the Journal, so the operation stays pending.
            guard let cells = journalRow(defenseID: id, in: state) else {
                throw state.works.contains { $0.id == defense.workID } ? TeacherSessionError.unknownStudent : TeacherSessionError.unknownWork
            }
            return row(.upsert(id: id, cells: cells))
        case .refreshSummaryCell(let studentID, let workID):
            // The run laid the Summary out first, since this operation needs it; with no model it cannot be planned.
            guard summary != nil else { throw TeacherSessionError.notConnected }
            return try summary!.cellChanges(studentID: studentID, workID: workID, in: state)
        }
    }
}

extension OutboxOperation {
    /// The sheet the operation writes to.
    var sheet: SheetKind {
        switch self {
        case .upsertStudent: .students
        case .upsertWork: .works
        case .upsertQuestion, .deleteQuestion: .questions
        case .upsertJournal, .deleteJournal: .journal
        case .refreshSummaryCell: .summary
        }
    }

    /// Operations that need the Summary laid out for the current lists before they are pushed.
    var needsSummaryLayout: Bool {
        switch self {
        case .upsertStudent, .upsertWork, .refreshSummaryCell: true
        case .upsertQuestion, .deleteQuestion, .upsertJournal, .deleteJournal: false
        }
    }
}
