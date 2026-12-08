import Foundation

/// What row 1 of an app Summary column holds.
enum SummaryColumnKey: Hashable {
    case work(UUID)
    case labTotal

    /// A Work ID by the ID rule or the trimmed `LAB_TOTAL`; nil for anything else, which marks the teacher's column.
    init?(sheetCell text: String) {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == SummaryLayout.labTotalMarker {
            self = .labTotal
        } else if let id = UUID(sheetCell: text) {
            self = .work(id)
        } else {
            return nil
        }
    }

    /// What the app writes into row 1 of a new column.
    var marker: CellContent {
        switch self {
        case .work(let id): .id(id)
        case .labTotal: .text(SummaryLayout.labTotalMarker)
        }
    }
}

/// The Summary sheet of one connected Subject (design notes, decision 3). Reads the sheet at most once and never
/// writes: it plans changes against its model, which it updates as if they were applied (ruling 7).
///
/// Layout changes insert, delete and move whole rows and columns, so the teacher's colours and Final Grades travel
/// with their cells; then only the app's own cells whose content differs are written. Each planned change sees the
/// sheet as the ones before it left it, and a row or column is inserted before anything is written into it.
struct SummarySheet {
    let connection: SpreadsheetConnection
    private let gateway: any SubjectSpreadsheetGateway
    private let timeZone: TimeZone
    private let currentState: () -> SubjectState?
    /// The sheet as read, with every change planned since; nil until the first read.
    private var model: SummaryModel?
    /// The lists of the last plan.
    private var plannedFor: SummaryLists?

    init(gateway: any SubjectSpreadsheetGateway, connection: SpreadsheetConnection, timeZone: TimeZone,
         currentState: @escaping () -> SubjectState?) {
        self.gateway = gateway
        self.connection = connection
        self.timeZone = timeZone
        self.currentState = currentState
    }

    /// The changes that bring the block into step with the current Students and Works, in order; [] when nothing
    /// differs, when the lists equal those of its last plan, or when `currentState()` is nil. Reads the sheet if it has
    /// no model yet. Throws `summaryLayoutDamaged` when the header rows are not where the app put them.
    mutating func layOutChanges() async throws -> [SheetChange] {
        let sheet = connection.title(of: .summary)
        let read = self.model == nil ? try await gateway.readContents(sheet: sheet, in: connection.spreadsheetID) : nil

        // Taken after the read: the lists may have changed during it, and the block follows what the phone holds now.
        guard let state = currentState() else { return [] }
        let lists = SummaryLists(state)
        guard lists != plannedFor else { return [] }

        var changes: [SheetChange] = []
        var model: SummaryModel
        if let existing = self.model {
            model = existing
        } else if let read, !read.isEmpty {
            model = SummaryModel(rows: read)
            // Rows added or removed above the block, or columns before it, would make the app write over the
            // teacher's cells.
            guard model.hasAppHeaders else { throw TeacherSessionError.summaryLayoutDamaged }
        } else {
            // The teacher emptied the sheet: start again from the header rows the sheet was created with.
            let headerRows = SheetKind.summary.headerRows.map { $0.map(CellContent.init(text:)) }
            changes = headerRows.enumerated().map { .writeRow($0.element, row: $0.offset, sheet: sheet) }
            model = SummaryModel(rows: headerRows)
        }

        func add(_ change: SheetChange) {
            changes.append(change)
            model.apply(change)
        }
        func write(_ content: CellContent, row: Int, column: Int) {
            add(.writeCell(content, note: .keep, whiteBackground: false, row: row, column: column, sheet: sheet))
        }
        /// Writes the Student's Work cell from the Defenses still on the phone (value and note); the background
        /// stays the sheet's. Nothing when the Student has no Defense of the Work.
        func refill(row: Int, column: Int, studentID: UUID, workID: UUID) {
            guard let cell = workCell(studentID: studentID, workID: workID, in: state) else { return }
            add(.writeCell(cell.value, note: .set(cell.note), whiteBackground: false, row: row, column: column, sheet: sheet))
        }

        let target = SummaryTarget(state)
        let columnSteps = SummaryLayout.steps(current: model.columnKeys, target: target.columnKeys)
        for step in columnSteps {
            let sheetStep = model.sheetStep(step, .columns)
            add(SheetChange(sheetStep, .columns, sheet: sheet))
            guard case .insert(let key, let column) = sheetStep else { continue }
            write(key.marker, row: 0, column: column)
            switch key {
            case .labTotal:
                // A new Lab Total column holds nothing of the teacher's yet.
                for row in model.appRows {
                    write(.formula(model.labTotalFormula(row: row, labIDs: target.labIDs)), row: row, column: column)
                }
            case .work(let workID):
                // A Work that comes back gets the cells of its Defenses still on the phone. Rows of Students being
                // added are filled when they are inserted; rows being removed are left alone.
                let staying = Set(target.students.map(\.id))
                for row in model.appRows {
                    guard let studentID = model.rowID(row), staying.contains(studentID) else { continue }
                    refill(row: row, column: column, studentID: studentID, workID: workID)
                }
            }
        }

        // Column steps are done, so the Lab Total column is where it stays.
        var insertedStudents: Set<UUID> = []
        for step in SummaryLayout.steps(current: model.rowIDs, target: target.students.map(\.id)) {
            let sheetStep = model.sheetStep(step, .rows)
            add(SheetChange(sheetStep, .rows, sheet: sheet))
            guard case .insert(let studentID, let row) = sheetStep,
                  let student = target.students.first(where: { $0.id == studentID }) else { continue }
            // One write fills the new (blank) row: ID, Full Name, Group and the Lab Total formula.
            let labTotalColumn = model.labTotalColumn
            var values = [CellContent](repeating: .empty, count: labTotalColumn + 1)
            values[0] = .id(studentID)
            values[1] = CellContent(text: student.fullName)
            values[2] = CellContent(text: student.group)
            values[labTotalColumn] = .formula(model.labTotalFormula(row: row, labIDs: target.labIDs))
            add(.writeRow(values, row: row, sheet: sheet))
            insertedStudents.insert(studentID)

            // A Student who comes back gets the Work cells of the Defenses still on the phone.
            for column in model.appColumns {
                guard case .work(let workID) = model.columnKey(column) else { continue }
                refill(row: row, column: column, studentID: studentID, workID: workID)
            }
        }

        // The block now matches the target: app column i is target column i, app row i is Student i.
        func update(_ text: String, row: Int, column: Int) {
            guard model.text(row: row, column: column) != text else { return }
            write(CellContent(text: text), row: row, column: column)
        }
        for (column, header) in zip(model.appColumns, target.headers) {
            update(header, row: 1, column: column)
        }
        let labTotalColumn = model.labTotalColumn
        for (row, student) in zip(model.appRows, target.students) {
            update(student.fullName, row: row, column: 1)
            update(student.group, row: row, column: 2)

            // Only the app's own formula is brought up to date; anything else is the teacher's. Sheets rewrites a
            // formula's references when columns are inserted, deleted or moved, so after any column step the text
            // the model holds may no longer be the sheet's, even when it equals the target: every app formula is
            // written again, except in the rows inserted above, which were written after the column steps.
            let formula = model.labTotalFormula(row: row, labIDs: target.labIDs)
            let mayBeStale = !columnSteps.isEmpty && !insertedStudents.contains(student.id)
            if case .formula(let existing) = model.content(row: row, column: labTotalColumn),
               SummaryLayout.isAppLabTotalFormula(existing), mayBeStale || existing != formula {
                write(.formula(formula), row: row, column: labTotalColumn)
            }
        }

        self.model = model
        plannedFor = lists
        return changes
    }

    /// The change that writes a Student's Work cell from `state`'s Defenses: value, the note of every Defense and a
    /// white background; with no Defense left, `.empty`, `.clear` and the background left as it is. Updates the
    /// model. [] when the Student's row or the Work's column is not in the Summary. Call only after
    /// `layOutChanges()` in the same push, since it needs the model; throws `notConnected` when there is none (the
    /// Subject was disconnected meanwhile), so the refresh stays pending instead of being dropped.
    mutating func cellChanges(studentID: UUID, workID: UUID, in state: SubjectState) throws -> [SheetChange] {
        guard var model else { throw TeacherSessionError.notConnected }
        guard let row = model.appRows.first(where: { model.rowID($0) == studentID }),
              let column = model.appColumns.first(where: { model.columnKey($0) == .work(workID) }) else { return [] }
        let sheet = connection.title(of: .summary)
        let change: SheetChange = if let cell = workCell(studentID: studentID, workID: workID, in: state) {
            .writeCell(cell.value, note: .set(cell.note), whiteBackground: true, row: row, column: column, sheet: sheet)
        } else {
            .writeCell(.empty, note: .clear, whiteBackground: false, row: row, column: column, sheet: sheet)
        }
        model.apply(change)
        self.model = model
        return [change]
    }

    /// A Student's Work cell from the Defenses on the phone: latest value and the note of every Defense; nil with none.
    private func workCell(studentID: UUID, workID: UUID, in state: SubjectState) -> (value: CellContent, note: String)? {
        let defenses = state.defenses.filter { $0.studentID == studentID && $0.workID == workID }
        let attempts = DefenseRules.attemptNumbers(of: defenses)
        guard let note = DefenseRules.summaryNote(defenses, attempts: attempts, timeZone: timeZone) else { return nil }
        return (DefenseRules.summaryValue(latest: DefenseRules.orderedByRecording(defenses).last), note)
    }
}

extension TeacherSession {
    /// `currentState` gives the Subject's state only while it is still connected to `connection`.
    func summarySheet(subjectID: UUID, connection: SpreadsheetConnection) -> SummarySheet {
        SummarySheet(gateway: gateway, connection: connection, timeZone: timeZone) { [weak self] in
            guard let state = try? self?.subjectState(subjectID), state.subject.connection == connection else { return nil }
            return state
        }
    }
}

/// The lists the Summary's layout follows.
private struct SummaryLists: Equatable {
    let students: [Student]
    let works: [Work]

    init(_ state: SubjectState) {
        students = state.students
        works = state.works
    }
}

/// The Summary block a Subject's lists call for: Labs in Works order, Lab Total, then the Individual Work;
/// Students by surname.
private struct SummaryTarget {
    let columnKeys: [SummaryColumnKey]
    let headers: [String]
    let labIDs: Set<UUID>
    let students: [Student]

    init(_ state: SubjectState) {
        let labs = state.works.filter { $0.kind == .lab }
        let individual = state.works.first { $0.kind == .individual }
        columnKeys = labs.map { .work($0.id) } + [.labTotal] + (individual.map { [.work($0.id)] } ?? [])
        headers = labs.map(\.name) + [SummaryLayout.labTotalHeader] + (individual.map { [$0.name] } ?? [])
        labIDs = Set(labs.map(\.id))
        students = state.students.sortedBySurname()
    }
}

/// The Summary's cells as read, kept in step with every change planned since. App columns are those from D on
/// whose row 1 holds a `SummaryColumnKey`; app rows are those from row 3 on with a Student ID in column A. Any other
/// column or row is the teacher's, wherever it is.
private struct SummaryModel {
    /// Rectangular: every row is as wide as the widest.
    private(set) var rows: [[CellContent]]

    init(rows: [[CellContent]]) {
        let width = max(rows.map(\.count).max() ?? 0, SummaryLayout.firstWorkColumn)
        self.rows = rows.map { $0 + Array(repeating: .empty, count: width - $0.count) }
    }

    /// The header guard: the hidden ID row and the header row are where the app put them.
    var hasAppHeaders: Bool {
        text(row: 0, column: 0) == "ID" && text(row: 1, column: 1) == "Full Name" && text(row: 1, column: 2) == "Group"
    }

    func content(row: Int, column: Int) -> CellContent {
        rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : .empty
    }

    /// As the sheet shows it; a formula shows as "".
    func text(row: Int, column: Int) -> String {
        content(row: row, column: column).displayedText
    }

    var appColumns: [Int] {
        (SummaryLayout.firstWorkColumn..<rows[0].count).filter { columnKey($0) != nil }
    }

    var appRows: [Int] {
        (SummaryLayout.firstStudentRow..<max(rows.count, SummaryLayout.firstStudentRow)).filter { rowID($0) != nil }
    }

    /// Row 1 of `column`; nil for the teacher's column.
    func columnKey(_ column: Int) -> SummaryColumnKey? {
        SummaryColumnKey(sheetCell: text(row: 0, column: column))
    }

    /// The Student ID in column A of `row` by the ID rule; nil for the teacher's row.
    func rowID(_ row: Int) -> UUID? {
        UUID(sheetCell: text(row: row, column: 0))
    }

    var columnKeys: [SummaryColumnKey] { appColumns.compactMap(columnKey) }
    var rowIDs: [UUID] { appRows.compactMap(rowID) }

    /// Only valid once the column steps are done; Lab Total is always among the target columns.
    var labTotalColumn: Int { appColumns.first { columnKey($0) == .labTotal }! }

    /// The formula over the Lab columns as they stand now, from the first to the last.
    func labTotalFormula(row: Int, labIDs: Set<UUID>) -> String {
        let labColumns = appColumns.filter { column in
            if case .work(let id) = columnKey(column) { labIDs.contains(id) } else { false }
        }
        let range = labColumns.first.map { $0...labColumns.last! }
        return SummaryLayout.labTotalFormula(row: row, labColumns: range)
    }

    /// Turns a step over the app's keys or IDs into the same step over sheet indices. An insert goes right after the
    /// preceding app column or row (or at the block's start), so the teacher's columns and rows after it stay
    /// after it: a new Lab never pulls a teacher's column into the Lab Total range.
    func sheetStep<ID>(_ step: LayoutStep<ID>, _ dimension: Dimension) -> LayoutStep<ID> {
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

    /// Updates the cells as the sheet will be once `change` is applied.
    mutating func apply(_ change: SheetChange) {
        switch change {
        case .insert(.columns, let index, _):
            for row in rows.indices { rows[row].insert(.empty, at: index) }
        case .insert(.rows, let index, _):
            rows.insert(Array(repeating: .empty, count: rows[0].count), at: index)
        case .delete(.columns, let index, _):
            for row in rows.indices { rows[row].remove(at: index) }
        case .delete(.rows, let index, _):
            rows.remove(at: index)
        case .move(.columns, let from, let to, _):
            for row in rows.indices { rows[row].insert(rows[row].remove(at: from), at: to) }
        case .move(.rows, let from, let to, _):
            rows.insert(rows.remove(at: from), at: to)
        case .writeRow(let values, let row, _):
            for (column, content) in values.enumerated() { rows[row][column] = content }
        case .writeCell(let content, _, _, let row, let column, _):
            rows[row][column] = content
        }
    }
}

private extension SheetChange {
    /// The sheet change that makes `step`, whose indices are the sheet's.
    init<ID>(_ step: LayoutStep<ID>, _ dimension: Dimension, sheet: String) {
        switch step {
        case .delete(let index): self = .delete(dimension, at: index, sheet: sheet)
        case .insert(_, let index): self = .insert(dimension, at: index, sheet: sheet)
        case .move(let from, let to): self = .move(dimension, from: from, to: to, sheet: sheet)
        }
    }
}

private extension CellContent {
    /// List text as a text cell; "" as an empty cell.
    init(text: String) {
        self = text.isEmpty ? .empty : .text(text)
    }
}
