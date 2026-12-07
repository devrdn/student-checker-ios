import Foundation

/// Writing the phone's pending changes (the outbox) to the Subject Spreadsheet, oldest first.
extension TeacherSession {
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

    /// Performs the pending operations in order until the outbox is empty or one fails; an operation leaves
    /// the outbox only after it succeeded. Works on the live working copy, so changes made meanwhile are kept
    /// (and pushed by this loop too). Call only while holding `syncGate`.
    ///
    /// When Students, Works or Summary cells are to be pushed, the Summary is first laid out for the lists;
    /// if the lists change while this push runs, it is laid out again before their operations are pushed.
    func pushOutbox(subjectID: UUID) async throws {
        var laidOutFor: SummaryLists?
        if (try? subjectState(subjectID))?.outbox.contains(where: \.needsSummaryLayout) == true {
            laidOutFor = try await layOutSummary(subjectID)
        }
        while let (connection, operation) = nextOperation(subjectID) {
            if operation.needsSummaryLayout, summaryLists(subjectID) != laidOutFor {
                laidOutFor = try await layOutSummary(subjectID)
            }
            try await perform(operation, subjectID: subjectID, connection: connection)
            commit { copy in
                guard let index = copy.subjects.firstIndex(where: { $0.subject.id == subjectID }),
                      copy.subjects[index].outbox.first == operation else { return }
                copy.subjects[index].outbox.removeFirst()
            }
        }
    }

    /// Lays out the Summary and returns the lists it was laid out for (taken first, so a change made during
    /// the layout counts as a change).
    private func layOutSummary(_ subjectID: UUID) async throws -> SummaryLists? {
        let lists = summaryLists(subjectID)
        try await reconcileSummary(subjectID: subjectID)
        return lists
    }

    private func summaryLists(_ subjectID: UUID) -> SummaryLists? {
        (try? subjectState(subjectID)).map { SummaryLists(students: $0.students, works: $0.works) }
    }

    private func nextOperation(_ subjectID: UUID) -> (SpreadsheetConnection, OutboxOperation)? {
        guard let state = try? subjectState(subjectID),
              let connection = state.subject.connection,
              let operation = state.outbox.first else { return nil }
        return (connection, operation)
    }

    /// The one place that turns an operation into gateway calls. An upsert whose item is no longer
    /// on the phone does nothing, which drops it. A Journal upsert whose row cannot be built throws instead.
    private func perform(_ operation: OutboxOperation, subjectID: UUID, connection: SpreadsheetConnection) async throws {
        let state = try subjectState(subjectID)
        switch operation {
        case .upsertStudent(let id):
            guard let student = state.students.first(where: { $0.id == id }) else { return }
            let subgroup = student.subgroup.map(CellContent.text) ?? .empty
            try await upsertRow(id: id, [.text(student.fullName), .text(student.group), subgroup], in: .students, connection)
        case .upsertWork(let id):
            guard let work = state.works.first(where: { $0.id == id }) else { return }
            try await upsertRow(id: id, [.text(work.name), .text(work.kind.rawValue)], in: .works, connection)
        case .upsertQuestion(let id):
            guard let question = state.questions.first(where: { $0.id == id }) else { return }
            try await upsertRow(id: id, [.text(question.workID.uuidString), .text(question.text)], in: .questions, connection)
        case .deleteQuestion(let id):
            try await deleteRow(id: id, in: .questions, connection)
        case .upsertJournal(let id):
            guard let defense = state.defenses.first(where: { $0.id == id }) else { return }
            // The Defense is still on the phone: its row must reach the Journal, so the operation stays pending.
            guard let cells = journalRow(defenseID: id, in: state) else {
                throw state.works.contains { $0.id == defense.workID } ? TeacherSessionError.unknownStudent : TeacherSessionError.unknownWork
            }
            try await upsertRow(id: id, Array(cells.dropFirst()), in: .journal, connection)
        case .deleteJournal(let id):
            try await deleteRow(id: id, in: .journal, connection)
        case .refreshSummaryCell(let studentID, let workID):
            try await refreshSummaryCell(studentID: studentID, workID: workID, subjectID: subjectID, connection)
        }
    }

    /// Writes a Student's Work cell in the Summary from the Defenses on the phone now: the latest Defense's value,
    /// a note listing every Defense and a white background; with no Defense left, an empty cell without a note in
    /// the teacher's colour. Does nothing when the Student's row or the Work's column is not in the Summary.
    private func refreshSummaryCell(studentID: UUID, workID: UUID, subjectID: UUID, _ connection: SpreadsheetConnection) async throws {
        let sheet = connection.title(of: .summary)
        let rows = try await gateway.readRows(sheet: sheet, in: connection.spreadsheetID)
        guard let (row, column) = SummaryLayout.cell(studentID: studentID, workID: workID, in: rows) else { return }
        if let cell = summaryCell(studentID: studentID, workID: workID, in: try subjectState(subjectID)) {
            try await gateway.writeCell(cell.value, note: .set(cell.note), whiteBackground: true, row: row, column: column, sheet: sheet, in: connection.spreadsheetID)
        } else {
            try await gateway.writeCell(.empty, note: .clear, whiteBackground: false, row: row, column: column, sheet: sheet, in: connection.spreadsheetID)
        }
    }

    /// Overwrites the row whose ID cell holds `id`, or appends a new row.
    private func upsertRow(id: UUID, _ values: [CellContent], in kind: SheetKind, _ connection: SpreadsheetConnection) async throws {
        let sheet = connection.title(of: kind)
        let cells = [CellContent.text(id.uuidString)] + values
        if let row = try await rowIndex(of: id, sheet: sheet, connection.spreadsheetID) {
            try await gateway.updateRow(cells, at: row, sheet: sheet, in: connection.spreadsheetID)
        } else {
            try await gateway.appendRow(cells, sheet: sheet, in: connection.spreadsheetID)
        }
    }

    /// Deletes the row whose ID cell holds `id`; nothing to do if there is none.
    private func deleteRow(id: UUID, in kind: SheetKind, _ connection: SpreadsheetConnection) async throws {
        let sheet = connection.title(of: kind)
        guard let row = try await rowIndex(of: id, sheet: sheet, connection.spreadsheetID) else { return }
        try await gateway.delete(.rows, at: row, sheet: sheet, in: connection.spreadsheetID)
    }

    /// The data row (below the header) whose first cell holds `id`, in any letter case and with any spaces around it.
    private func rowIndex(of id: UUID, sheet: String, _ spreadsheet: SpreadsheetID) async throws -> Int? {
        try await gateway.readRows(sheet: sheet, in: spreadsheet).dropFirst().firstIndex { cells in
            cells.first.flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespaces)) } == id
        }
    }
}

/// The lists the Summary's layout follows.
private struct SummaryLists: Equatable {
    var students: [Student]
    var works: [Work]
}
