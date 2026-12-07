import Foundation

/// Keeping the Summary's block (Work columns, Student rows) in step with the Subject's Works and Students.
/// Layout changes insert, delete and move whole rows and columns, so the teacher's colours and Final Grades
/// travel with their cells; then only the app's own cells whose text differs are written.
extension TeacherSession {
    /// Call only while holding `syncGate`; never pushes or syncs itself.
    func reconcileSummary(subjectID: UUID) async throws {
        guard let connection = try subjectState(subjectID).subject.connection else { return }
        let sheet = connection.title(of: .summary)
        let spreadsheet = connection.spreadsheetID
        var rows = try await gateway.readRows(sheet: sheet, in: spreadsheet)

        // The lists may have changed during the read: lay out what the phone holds now.
        guard let state = try? subjectState(subjectID), state.subject.connection == connection else { return }
        let target = SummaryTarget(state)
        let currentColumns = Array((rows.first ?? []).dropFirst(SummaryLayout.firstWorkColumn).prefix { !$0.isEmpty })
        let currentRows = rows.dropFirst(SummaryLayout.firstStudentRow).prefix { !($0.first ?? "").isEmpty }.map { $0[0] }

        // A rectangular model of the sheet's text, kept in step with every structural change below.
        let width = max(rows.map(\.count).max() ?? 0, SummaryLayout.firstWorkColumn + currentColumns.count)
        rows = rows.map { $0 + Array(repeating: "", count: width - $0.count) }
        while rows.count < SummaryLayout.firstStudentRow { rows.append(Array(repeating: "", count: width)) }

        let columnSteps = SummaryLayout.steps(current: currentColumns, target: target.columnIDs)
        for step in columnSteps.map({ $0.shifted(by: SummaryLayout.firstWorkColumn) }) {
            try await applyToSheet(step, on: .columns, sheet: sheet, spreadsheet)
            for index in rows.indices { step.apply(to: &rows[index]) { _ in "" } }
        }
        let rowSteps = SummaryLayout.steps(current: currentRows, target: target.students.map(\.id.uuidString))
        let blankRow = Array(repeating: "", count: rows[0].count)
        for step in rowSteps.map({ $0.shifted(by: SummaryLayout.firstStudentRow) }) {
            try await applyToSheet(step, on: .rows, sheet: sheet, spreadsheet)
            step.apply(to: &rows) { _ in blankRow }
        }

        // The block now matches the target: column firstWorkColumn + i is target column i, row firstStudentRow + i is Student i.
        var writes: [(row: Int, column: Int, content: CellContent)] = []
        func write(_ text: String, row: Int, column: Int) {
            guard rows[row][column] != text else { return }
            writes.append((row, column, text.isEmpty ? .empty : .text(text)))
        }
        for (index, column) in target.columnIDs.enumerated() {
            write(column, row: 0, column: SummaryLayout.firstWorkColumn + index)
            write(target.headers[index], row: 1, column: SummaryLayout.firstWorkColumn + index)
        }

        let insertedRows = Set(rowSteps.compactMap(\.insertedID))
        let labTotalColumnInserted = columnSteps.contains { $0.insertedID == SummaryLayout.labTotalMarker }
        for (index, student) in target.students.enumerated() {
            let row = SummaryLayout.firstStudentRow + index
            write(student.id.uuidString, row: row, column: 0)
            write(student.fullName, row: row, column: 1)
            write(student.group, row: row, column: 2)

            let formula = SummaryLayout.labTotalFormula(row: row, labCount: target.labCount)
            if insertedRows.contains(student.id.uuidString) || labTotalColumnInserted {
                writes.append((row, target.labTotalColumn, .formula(formula)))
            } else if rows[row][target.labTotalColumn].isEmpty {
                // Formulas read as "": only the app's own formula is brought up to date; anything else is the teacher's.
                let content = try await gateway.readCell(row: row, column: target.labTotalColumn, sheet: sheet, in: spreadsheet)
                if case .formula(let existing) = content, SummaryLayout.isAppLabTotalFormula(existing), existing != formula {
                    writes.append((row, target.labTotalColumn, .formula(formula)))
                }
            }
        }

        for (row, column, content) in writes {
            try await gateway.writeCell(content, note: .keep, whiteBackground: false, row: row, column: column, sheet: sheet, in: spreadsheet)
        }
    }

    private func applyToSheet(_ step: LayoutStep, on dimension: Dimension, sheet: String, _ spreadsheet: SpreadsheetID) async throws {
        switch step {
        case .delete(let index):
            try await gateway.delete(dimension, at: index, sheet: sheet, in: spreadsheet)
        case .insert(_, let index):
            try await gateway.insert(dimension, at: index, sheet: sheet, in: spreadsheet)
        case .move(let from, let to):
            try await gateway.move(dimension, from: from, to: to, sheet: sheet, in: spreadsheet)
        }
    }
}

extension OutboxOperation {
    /// Operations that need the Summary laid out for the current lists before they are pushed.
    var needsSummaryLayout: Bool {
        switch self {
        case .upsertStudent, .upsertWork, .refreshSummaryCell: true
        case .upsertQuestion, .deleteQuestion, .upsertJournal, .deleteJournal: false
        }
    }
}

/// The Summary block a Subject's lists call for: Labs in Works order, Lab Total, then the Individual Work;
/// Students by surname.
private struct SummaryTarget {
    let columnIDs: [String]
    let headers: [String]
    let students: [Student]
    let labCount: Int

    init(_ state: SubjectState) {
        let labs = state.works.filter { $0.kind == .lab }
        let individual = state.works.first { $0.kind == .individual }
        columnIDs = labs.map(\.id.uuidString) + [SummaryLayout.labTotalMarker] + (individual.map { [$0.id.uuidString] } ?? [])
        headers = labs.map(\.name) + [SummaryLayout.labTotalHeader] + (individual.map { [$0.name] } ?? [])
        students = state.students.sortedBySurname()
        labCount = labs.count
    }

    var labTotalColumn: Int { SummaryLayout.firstWorkColumn + labCount }
}

private extension LayoutStep {
    func shifted(by offset: Int) -> LayoutStep {
        switch self {
        case .delete(let index): .delete(at: index + offset)
        case .insert(let id, let index): .insert(id: id, at: index + offset)
        case .move(let from, let to): .move(from: from + offset, to: to + offset)
        }
    }

    var insertedID: String? {
        if case .insert(let id, _) = self { id } else { nil }
    }
}
