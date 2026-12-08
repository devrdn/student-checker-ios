import Foundation

/// Keeping the Summary's block (Work columns, Student rows) in step with the Subject's Works and Students.
/// Layout changes insert, delete and move whole rows and columns, so the teacher's colours and Final Grades
/// travel with their cells; then only the app's own cells whose content differs are written. The sheet is read
/// once, whatever the number of Students.
extension TeacherSession {
    /// Throws `summaryLayoutDamaged`, writing nothing, when the header rows are not where the app put them.
    /// Call only while holding `syncGate`; never pushes or syncs itself.
    func reconcileSummary(subjectID: UUID) async throws {
        guard let connection = try subjectState(subjectID).subject.connection else { return }
        let sheet = connection.title(of: .summary)
        let spreadsheet = connection.spreadsheetID
        let read = try await gateway.readContents(sheet: sheet, in: spreadsheet)

        // The lists may have changed during the read: lay out what the phone holds now.
        guard let state = try? subjectState(subjectID), state.subject.connection == connection else { return }
        let target = SummaryTarget(state)

        var summary: SummaryModel
        if read.isEmpty {
            // The teacher emptied the sheet: start again from the header rows the sheet was created with.
            let headerRows = SheetKind.summary.headerRows
            for (row, texts) in headerRows.enumerated() {
                try await gateway.updateRow(texts.map(CellContent.init(text:)), at: row, sheet: sheet, in: spreadsheet)
            }
            summary = SummaryModel(rows: headerRows.map { $0.map(CellContent.init(text:)) })
        } else {
            summary = SummaryModel(rows: read)
            // Rows added or removed above the block, or columns before it, would make the app write over the
            // teacher's cells.
            guard summary.text(row: 0, column: 0) == "ID", summary.text(row: 1, column: 1) == "Full Name",
                  summary.text(row: 1, column: 2) == "Group" else {
                throw TeacherSessionError.summaryLayoutDamaged
            }
        }

        func write(_ content: CellContent, row: Int, column: Int) async throws {
            try await gateway.writeCell(content, note: .keep, whiteBackground: false, row: row, column: column, sheet: sheet, in: spreadsheet)
        }
        /// Writes the Student's Work cell from the Defenses still on the phone (value and note); the background
        /// stays the sheet's. Nothing when the Student has no Defense of the Work.
        func refill(row: Int, column: Int, studentID: UUID) async throws {
            guard let workID = UUID(sheetCell: summary.text(row: 0, column: column)),
                  let cell = summaryCell(studentID: studentID, workID: workID, in: state) else { return }
            try await gateway.writeCell(cell.value, note: .set(cell.note), whiteBackground: false, row: row, column: column, sheet: sheet, in: spreadsheet)
        }

        // Each inserted column or row gets its marker or ID right away, before the next call: one left blank
        // would be the teacher's from then on.
        for step in SummaryLayout.steps(current: summary.columnIDs, target: target.columnIDs) {
            let sheetStep = summary.sheetStep(step, .columns)
            try await applyToSheet(sheetStep, .columns, sheet: sheet, spreadsheet)
            summary.apply(sheetStep, .columns)
            guard case .insert(let id, let column) = sheetStep else { continue }
            try await write(.text(id), row: 0, column: column)
            summary.set(.text(id), row: 0, column: column)
            if id == SummaryLayout.labTotalMarker {
                // A new Lab Total column holds nothing of the teacher's yet.
                for row in summary.appRows {
                    let formula = summary.labTotalFormula(row: row, labIDs: target.labIDs)
                    try await write(.formula(formula), row: row, column: column)
                    summary.set(.formula(formula), row: row, column: column)
                }
            } else {
                // A Work that comes back gets the cells of its Defenses still on the phone. Rows of Students
                // being added are filled when they are inserted; rows being removed are left alone.
                let staying = Set(target.students.map(\.id))
                for row in summary.appRows {
                    guard let studentID = UUID(sheetCell: summary.text(row: row, column: 0)), staying.contains(studentID) else { continue }
                    try await refill(row: row, column: column, studentID: studentID)
                }
            }
        }

        // Column steps are done, so the Lab Total column is where it stays.
        for step in SummaryLayout.steps(current: summary.rowIDs, target: target.students.map(\.id.uuidString)) {
            let sheetStep = summary.sheetStep(step, .rows)
            try await applyToSheet(sheetStep, .rows, sheet: sheet, spreadsheet)
            summary.apply(sheetStep, .rows)
            guard case .insert(let id, let row) = sheetStep, let student = target.students.first(where: { $0.id.uuidString == id }) else { continue }
            // One call fills the new (blank) row: ID, Full Name, Group and the Lab Total formula.
            let labTotalColumn = summary.labTotalColumn
            let formula = summary.labTotalFormula(row: row, labIDs: target.labIDs)
            var values = [CellContent](repeating: .empty, count: labTotalColumn + 1)
            values[0] = .text(id)
            values[1] = CellContent(text: student.fullName)
            values[2] = CellContent(text: student.group)
            values[labTotalColumn] = .formula(formula)
            try await gateway.updateRow(values, at: row, sheet: sheet, in: spreadsheet)
            for (column, content) in values.enumerated() {
                summary.set(content, row: row, column: column)
            }

            // A Student who comes back gets the Work cells of the Defenses still on the phone.
            for column in summary.appColumns {
                try await refill(row: row, column: column, studentID: student.id)
            }
        }

        // The block now matches the target: app column i is target column i, app row i is Student i.
        var writes: [(row: Int, column: Int, content: CellContent)] = []
        func update(_ text: String, row: Int, column: Int) {
            guard summary.text(row: row, column: column) != text else { return }
            writes.append((row, column, CellContent(text: text)))
        }
        for (column, header) in zip(summary.appColumns, target.headers) {
            update(header, row: 1, column: column)
        }
        let labTotalColumn = summary.labTotalColumn
        for (row, student) in zip(summary.appRows, target.students) {
            update(student.fullName, row: row, column: 1)
            update(student.group, row: row, column: 2)

            // Only the app's own formula is brought up to date; anything else is the teacher's.
            let formula = summary.labTotalFormula(row: row, labIDs: target.labIDs)
            if case .formula(let existing) = summary.content(row: row, column: labTotalColumn),
               SummaryLayout.isAppLabTotalFormula(existing), existing != formula {
                writes.append((row, labTotalColumn, .formula(formula)))
            }
        }

        for (row, column, content) in writes {
            try await write(content, row: row, column: column)
        }
    }

    private func applyToSheet(_ step: LayoutStep, _ dimension: Dimension, sheet: String, _ spreadsheet: SpreadsheetID) async throws {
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
    let labIDs: Set<String>
    let students: [Student]

    init(_ state: SubjectState) {
        let labs = state.works.filter { $0.kind == .lab }
        let individual = state.works.first { $0.kind == .individual }
        columnIDs = labs.map(\.id.uuidString) + [SummaryLayout.labTotalMarker] + (individual.map { [$0.id.uuidString] } ?? [])
        headers = labs.map(\.name) + [SummaryLayout.labTotalHeader] + (individual.map { [$0.name] } ?? [])
        labIDs = Set(labs.map(\.id.uuidString))
        students = state.students.sortedBySurname()
    }
}

/// The Summary's cells as the app last saw them, kept in step with every change the app makes, so the sheet is
/// read only once. App columns are those from D on with an app marker (a UUID or LAB_TOTAL) in row 1; app rows
/// are those from row 3 on with a UUID in column A. Any other column or row is the teacher's, wherever it is.
private struct SummaryModel {
    /// Rectangular: every row is as wide as the widest.
    private(set) var rows: [[CellContent]]

    init(rows: [[CellContent]]) {
        let width = max(rows.map(\.count).max() ?? 0, SummaryLayout.firstWorkColumn)
        self.rows = rows.map { $0 + Array(repeating: .empty, count: width - $0.count) }
    }

    func content(row: Int, column: Int) -> CellContent {
        rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : .empty
    }

    /// As the sheet shows it; a formula shows as "".
    func text(row: Int, column: Int) -> String {
        content(row: row, column: column).displayedText
    }

    mutating func set(_ content: CellContent, row: Int, column: Int) {
        rows[row][column] = content
    }

    var appColumns: [Int] {
        (SummaryLayout.firstWorkColumn..<rows[0].count).filter { columnMarker($0) != nil }
    }

    var appRows: [Int] {
        (SummaryLayout.firstStudentRow..<max(rows.count, SummaryLayout.firstStudentRow)).filter { rowID($0) != nil }
    }

    /// The app marker in row 1 of `column` by the ID rule: the canonical `uuidString` or `LAB_TOTAL`; nil for the teacher's column.
    private func columnMarker(_ column: Int) -> String? {
        let text = text(row: 0, column: column)
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == SummaryLayout.labTotalMarker { return SummaryLayout.labTotalMarker }
        return UUID(sheetCell: text)?.uuidString
    }

    /// The Student ID in column A of `row` by the ID rule, canonical; nil for the teacher's row.
    private func rowID(_ row: Int) -> String? {
        UUID(sheetCell: text(row: row, column: 0))?.uuidString
    }

    var columnIDs: [String] { appColumns.compactMap(columnMarker) }
    var rowIDs: [String] { appRows.compactMap(rowID) }

    /// Only valid once the column steps are done; Lab Total is always among the target columns.
    var labTotalColumn: Int { appColumns.first { columnMarker($0) == SummaryLayout.labTotalMarker }! }

    /// The formula over the Lab columns as they stand now, from the first to the last.
    func labTotalFormula(row: Int, labIDs: Set<String>) -> String {
        let labColumns = appColumns.filter { columnMarker($0).map(labIDs.contains) ?? false }
        let range = labColumns.first.map { $0...labColumns.last! }
        return SummaryLayout.labTotalFormula(row: row, labColumns: range)
    }

    /// Turns a step over the app's IDs into the same step over sheet indices. An insert goes right after the
    /// preceding app column or row (or at the block's start), so the teacher's columns and rows after it stay
    /// after it: a new Lab never pulls a teacher's column into the Lab Total range.
    func sheetStep(_ step: LayoutStep, _ dimension: Dimension) -> LayoutStep {
        let indices = dimension == .columns ? appColumns : appRows
        let start = dimension == .columns ? SummaryLayout.firstWorkColumn : SummaryLayout.firstStudentRow
        switch step {
        case .delete(let position):
            return .delete(at: indices[position])
        case .insert(let id, let position):
            return .insert(id: id, at: position > 0 ? indices[position - 1] + 1 : start)
        case .move(let from, let to):
            return .move(from: indices[from], to: indices[to])
        }
    }

    mutating func apply(_ sheetStep: LayoutStep, _ dimension: Dimension) {
        switch dimension {
        case .columns:
            for index in rows.indices { sheetStep.apply(to: &rows[index]) { _ in .empty } }
        case .rows:
            let blankRow = Array(repeating: CellContent.empty, count: rows[0].count)
            sheetStep.apply(to: &rows) { _ in blankRow }
        }
    }
}

private extension CellContent {
    /// List text as a text cell; "" as an empty cell.
    init(text: String) {
        self = text.isEmpty ? .empty : .text(text)
    }
}
