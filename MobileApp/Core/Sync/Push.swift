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

    /// Applies `change` to the Subject, queues `operations` and saves, then tries to push. A failed push
    /// is ignored: the changes stay pending until the next push.
    func commitAndPush(subjectID: UUID, _ operations: [OutboxOperation], _ change: (inout SubjectState) -> Void) async {
        commit {
            let index = $0.indexOfSubject(subjectID)
            change(&$0.subjects[index])
            $0.subjects[index].outbox += operations
        }
        try? await push(subjectID: subjectID)
    }

    /// Pushes one Subject's outbox once no other sync is running.
    func push(subjectID: UUID) async throws {
        try await syncGate.run { try await pushOutbox(subjectID: subjectID) }
    }

    /// Pushes the outbox in runs until it is empty or a run fails; a run leaves the outbox only after its batch
    /// succeeded, and only while it is still at the front. Works on the live working copy, so changes made meanwhile
    /// are kept (and pushed by this loop too). Call only while holding `syncGate`.
    ///
    /// When Students, Works or Summary cells are to be pushed, the Summary is first laid out for the lists;
    /// if the lists change while this push runs, it is laid out again before a run with their operations.
    /// One `SummarySheet` serves the whole push; a failed layout batch ends the push, and the module with it.
    func pushOutbox(subjectID: UUID) async throws {
        var summary: SummarySheet?
        if let state = try? subjectState(subjectID), let connection = state.subject.connection,
           state.outbox.contains(where: \.needsSummaryLayout) {
            try await layOutSummary(&summary, subjectID: subjectID, connection: connection)
        }
        while let (connection, candidates) = nextRun(subjectID) {
            if candidates.contains(where: \.needsSummaryLayout) {
                try await layOutSummary(&summary, subjectID: subjectID, connection: connection)
            }
            let run: [OutboxOperation]
            if case .refreshSummaryCell(let studentID, let workID) = candidates[0] {
                try await refreshSummaryCell(studentID: studentID, workID: workID, subjectID: subjectID, connection)
                run = candidates
            } else {
                run = try await pushRun(candidates, subjectID: subjectID, connection: connection)
            }
            commit { copy in
                guard let index = copy.subjects.firstIndex(where: { $0.subject.id == subjectID }),
                      copy.subjects[index].outbox.starts(with: run) else { return }
                copy.subjects[index].outbox.removeFirst(run.count)
            }
        }
    }

    /// Sends the Summary's layout changes, if any, as one batch. Makes `summary` the first time, and again when the
    /// Subject is now connected elsewhere; it reads the sheet only once and plans nothing while the lists are those
    /// it last laid out.
    private func layOutSummary(_ summary: inout SummarySheet?, subjectID: UUID, connection: SpreadsheetConnection) async throws {
        if summary?.connection != connection {
            summary = summarySheet(subjectID: subjectID, connection: connection)
        }
        let changes = try await summary!.layOutChanges()
        if !changes.isEmpty {
            try await gateway.batchUpdate(changes, in: connection.spreadsheetID)
        }
    }

    /// The first `maxRunLength` operations of the outbox, stopping before the first Summary cell; when the outbox
    /// starts with a Summary cell, that one operation.
    private func nextRun(_ subjectID: UUID) -> (connection: SpreadsheetConnection, candidates: [OutboxOperation])? {
        guard let state = try? subjectState(subjectID),
              let connection = state.subject.connection,
              let first = state.outbox.first else { return nil }
        if case .refreshSummaryCell = first { return (connection, [first]) }
        let candidates = state.outbox.prefix(Self.maxRunLength).prefix { operation in
            if case .refreshSummaryCell = operation { false } else { true }
        }
        return (connection, Array(candidates))
    }

    /// Sends the longest prefix of `candidates` that can be built as one batch, reading each ID-keyed sheet's ID
    /// column once, and returns that prefix. Throws when not even the first operation can be built.
    private func pushRun(_ candidates: [OutboxOperation], subjectID: UUID, connection: SpreadsheetConnection) async throws -> [OutboxOperation] {
        var plans: [SheetKind: IDColumnPlan] = [:]
        for kind in SheetKind.allCases where kind != .summary && candidates.contains(where: { $0.sheet == kind }) {
            let sheet = IDKeyedSheet(kind, in: connection)
            plans[kind] = IDColumnPlan(sheet, idColumn: try await gateway.readColumn(0, sheet: sheet.title, in: connection.spreadsheetID))
        }
        // Taken after the reads, so the rows hold what is on the phone now.
        let state = try subjectState(subjectID)
        var changes: [SheetChange] = []
        var built = 0
        for operation in candidates {
            do {
                if let write = try rowWrite(for: operation, in: state) {
                    changes += plans[operation.sheet]!.changes(for: write)
                }
            } catch {
                if built == 0 { throw error }
                break
            }
            built += 1
        }
        if !changes.isEmpty { try await gateway.batchUpdate(changes, in: connection.spreadsheetID) }
        return Array(candidates.prefix(built))
    }

    /// The row an ID-keyed sheet's operation writes, as the item is on the phone now. An upsert whose item is no
    /// longer on the phone gives nil, which drops it. A Journal upsert whose row cannot be built throws instead.
    private func rowWrite(for operation: OutboxOperation, in state: SubjectState) throws -> RowWrite? {
        switch operation {
        case .upsertStudent(let id):
            return state.students.first { $0.id == id }.map { .upsert(id: id, cells: StudentsSheet.cells($0)) }
        case .upsertWork(let id):
            return state.works.first { $0.id == id }.map { .upsert(id: id, cells: WorksSheet.cells($0)) }
        case .upsertQuestion(let id):
            return state.questions.first { $0.id == id }.map { .upsert(id: id, cells: QuestionsSheet.cells($0)) }
        case .deleteQuestion(let id), .deleteJournal(let id):
            return .delete(id: id)
        case .upsertJournal(let id):
            guard let defense = state.defenses.first(where: { $0.id == id }) else { return nil }
            // The Defense is still on the phone: its row must reach the Journal, so the operation stays pending.
            guard let cells = journalRow(defenseID: id, in: state) else {
                throw state.works.contains { $0.id == defense.workID } ? TeacherSessionError.unknownStudent : TeacherSessionError.unknownWork
            }
            return .upsert(id: id, cells: cells)
        case .refreshSummaryCell:
            preconditionFailure("A run holds no Summary operation")
        }
    }

    /// Writes a Student's Work cell in the Summary from the Defenses on the phone now: the latest Defense's value,
    /// a note listing every Defense and a white background; with no Defense left, an empty cell without a note in
    /// the teacher's colour. Does nothing when the Student's row or the Work's column is not in the Summary.
    private func refreshSummaryCell(studentID: UUID, workID: UUID, subjectID: UUID, _ connection: SpreadsheetConnection) async throws {
        let sheet = connection.title(of: .summary)
        let rows = try await gateway.readRows(sheet: sheet, in: connection.spreadsheetID)
        guard let (row, column) = SummaryLayout.cell(studentID: studentID, workID: workID, in: rows) else { return }
        if let cell = SummarySheet.workCell(studentID: studentID, workID: workID, in: try subjectState(subjectID), timeZone: timeZone) {
            try await gateway.writeCell(cell.value, note: .set(cell.note), whiteBackground: true, row: row, column: column, sheet: sheet, in: connection.spreadsheetID)
        } else {
            try await gateway.writeCell(.empty, note: .clear, whiteBackground: false, row: row, column: column, sheet: sheet, in: connection.spreadsheetID)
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
