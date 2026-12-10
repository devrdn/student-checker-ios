import Foundation

/// What row 1 of an app column of a Group sheet holds.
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

/// What one layout of the Group sheets sends, in this order: the sheets to create, then the changes as one batch.
struct GroupSheetsLayout: Equatable {
    /// Group sheets to add with `addSheets` before `changes` are sent.
    var newSheets: [NewSheet] = []
    var changes: [SheetChange] = []
    /// The Group sheets with Students, as titled in the spreadsheet: the next `SubjectState.groupSheetTitles`.
    var sheetTitles: [String] = []
}

/// The Group sheets of one connected Subject, one per Group (design notes, decision 3). Reads each sheet at most once,
/// all of those it needs in one request, and never writes: it plans changes against its models, which it updates as
/// if they were applied (ruling 7).
///
/// The Students are split by their Group sheet's title, compared ignoring case, as Sheets compares titles: Groups
/// whose titles differ only in case share one sheet, titled after the first of them in sorted order. A layout visits
/// those sheets and the ones of `SubjectState.groupSheetTitles`, so a Group whose last Student left still loses their
/// row. A visited sheet that is missing (never made, renamed or deleted by hand) is created when its Group has
/// Students, and dropped otherwise.
///
/// Within each sheet, layout changes insert, delete and move whole rows and columns, so the teacher's colours and
/// Final Grades travel with their cells; then only the app's own cells whose content differs are written. Each planned
/// change sees the sheet as the ones before it left it, and a row or column is inserted before anything is written
/// into it. A Student who changes Group leaves one sheet and joins another, which gets their cells from the Defenses
/// on the phone. A sheet's changes that insert a row or column end with one `.restyle` of it; no other change does,
/// so a Defense never restyles (`GroupSheetStyle`).
struct GroupSheets {
    let connection: SpreadsheetConnection
    private let gateway: any SubjectSpreadsheetGateway
    private let timeZone: TimeZone
    /// Sorts the Students by surname, reusing an earlier sort of the same list.
    private let sortedBySurname: ([Student]) -> [Student]
    private let currentState: () -> SubjectState?
    /// Titles of the last plan's Group sheets with Students; nil before the first plan.
    private(set) var sheetTitles: [String]?
    /// The sheets read or created, by `key(of:)` of their title, each with every change planned since.
    private var sheets: [String: GroupSheet] = [:]
    /// Keys of the titles read as missing and not created since.
    private var missing: Set<String> = []

    init(gateway: any SubjectSpreadsheetGateway, connection: SpreadsheetConnection, timeZone: TimeZone,
         sortedBySurname: @escaping ([Student]) -> [Student], currentState: @escaping () -> SubjectState?) {
        self.gateway = gateway
        self.connection = connection
        self.timeZone = timeZone
        self.sortedBySurname = sortedBySurname
        self.currentState = currentState
    }

    /// The sheets to create and the changes that bring every visited Group sheet into step with the current Students
    /// and Works, in order; nothing for a sheet whose Students and Works equal those of its last plan, and nothing at
    /// all when `currentState()` is nil. Reads, in one request, the visited sheets it has no model of; then takes the
    /// state again, and reads the sheets that state calls for if it has not yet. When a sheet is to be made, first asks
    /// once for the spreadsheet's titles and reads instead a sheet whose title differs only in case. Throws `sheetLayoutDamaged` with a
    /// sheet's title when its header rows are not where the app put them, so a teacher's own sheet of that title is
    /// never written. Cells it fills again read their Defenses from `index`, which a push shares with its cell changes.
    mutating func layOutChanges(index: inout StudentWorkIndex) async throws -> GroupSheetsLayout {
        guard var state = currentState() else { return GroupSheetsLayout() }
        // Worked out once per state: `visits` depends only on it and on `sheets`, which this loop does not change.
        var stateVisits = visits(state)
        var read: [String: ReadSheet] = [:]
        var hasLookedForCaseVariants = false
        while true {
            var toRead = stateVisits.map(\.title).filter { title in
                let key = Self.key(of: title)
                return sheets[key] == nil && !missing.contains(key) && read[key] == nil
            }
            if toRead.isEmpty, !hasLookedForCaseVariants {
                // A sheet about to be made may exist under a title that differs only in case (the Subject's name typed
                // in another case, or a sheet made by hand), which Sheets would refuse to add: such a sheet is that
                // Group's sheet, read under its own title. Asked once, and only when a sheet is to be made.
                let toMake = stateVisits.filter { visit in
                    let key = Self.key(of: visit.title)
                    let isMissing = if case .missing = read[key] { true } else { missing.contains(key) }
                    return !visit.students.isEmpty && sheets[key] == nil && isMissing
                }
                guard !toMake.isEmpty else { break }
                hasLookedForCaseVariants = true
                let existing = try await gateway.info(of: connection.spreadsheetID).sheetTitles
                toRead = toMake.compactMap { visit in
                    existing.first { Self.key(of: $0) == Self.key(of: visit.title) && $0 != visit.title }
                }
                if toRead.isEmpty {
                    guard let current = currentState() else { return GroupSheetsLayout() }
                    state = current
                    stateVisits = visits(state)
                    continue
                }
            }
            guard !toRead.isEmpty else { break }
            let contents = try await gateway.readContents(sheets: toRead, in: connection.spreadsheetID)
            for (title, rows) in zip(toRead, contents) {
                read[Self.key(of: title)] = rows.map { .rows(title: title, $0) } ?? .missing
            }
            // Taken after the requests: the lists may have changed meanwhile, and the sheets follow what the phone
            // holds now.
            guard let current = currentState() else { return GroupSheetsLayout() }
            state = current
            stateVisits = visits(state)
        }

        // Planned on copies, kept only once every sheet is planned: a damaged sheet stops the whole layout.
        var sheets = self.sheets
        var missing = self.missing
        var layout = GroupSheetsLayout()
        for visit in stateVisits {
            let key = Self.key(of: visit.title)
            var sheet: GroupSheet
            if let existing = sheets[key] {
                sheet = existing
            } else if case .rows(let title, let rows) = read[key] {
                missing.remove(key)
                if rows.isEmpty {
                    // The teacher emptied the sheet: start again from the header rows it was created with.
                    sheet = GroupSheet(title: title, model: SummaryModel(rows: Self.headerRows))
                    layout.changes += Self.headerRows.enumerated().map { .writeRow($0.element, row: $0.offset, sheet: title) }
                } else {
                    sheet = GroupSheet(title: title, model: SummaryModel(rows: rows))
                    // Rows added or removed above the block, or columns before it, would make the app write over the
                    // teacher's cells; a sheet the teacher made under this title has no such header at all.
                    guard sheet.model.hasAppHeaders else { throw TeacherSessionError.sheetLayoutDamaged(title) }
                }
            } else {
                // Missing: made again only for a Group with Students.
                guard !visit.students.isEmpty else {
                    missing.insert(key)
                    continue
                }
                missing.remove(key)
                layout.newSheets.append(GroupSheetLayout.newSheet(title: visit.title))
                sheet = GroupSheet(title: visit.title, model: SummaryModel(rows: Self.headerRows))
            }

            let lists = SheetLists(students: visit.students, works: state.works)
            if lists != sheet.plannedFor {
                let changes = plan(&sheet.model, title: sheet.title, students: visit.students, state: state, index: &index)
                layout.changes += changes
                // An inserted row or column starts plain: the sheet's cell formats are applied again, once, over the
                // grid these changes leave (`GroupSheetStyle`). Every sheet planned here passed the header guard, so
                // its rows are the app's: that includes a sheet the teacher made under a title differing only in case
                // with the app's header rows, which is taken as the app's sheet and restyled like one.
                if changes.contains(where: \.isInsert) { layout.changes.append(.restyle(sheet: sheet.title)) }
                sheet.plannedFor = lists
            }
            sheets[key] = sheet
            if !visit.students.isEmpty { layout.sheetTitles.append(sheet.title) }
        }

        self.sheets = sheets
        self.missing = missing
        sheetTitles = layout.sheetTitles
        return layout
    }

    /// The change that writes a Student's Work cell from `state`'s Defenses: value, the note of every Defense and a
    /// white background; with no Defense left, `.empty`, `.clear` and the background left as it is. The cell is on
    /// the sheet of the Student's Group in `state`. `defenses` holds `state.defenses` by Student and Work, in their
    /// order: a push groups them once for all its cells. Updates the model. [] when the Student, their row or the
    /// Work's column is not there. Call only after `layOutChanges()` in the same push, since it needs the models;
    /// throws `notConnected` when that made no plan (the Subject was disconnected meanwhile), so the refresh stays
    /// pending instead of being dropped.
    mutating func cellChanges(studentID: UUID, workID: UUID, in state: SubjectState,
                              defenses: [StudentWork: [Defense]]) throws -> [SheetChange] {
        guard sheetTitles != nil else { throw TeacherSessionError.notConnected }
        guard let student = state.students.first(where: { $0.id == studentID }) else { return [] }
        let key = Self.key(of: connection.groupSheetTitle(subject: state.subject.name, group: student.group))
        guard var sheet = sheets[key],
              let row = sheet.model.appRows.first(where: { sheet.model.rowID($0) == studentID }),
              let column = sheet.model.appColumns.first(where: { sheet.model.columnKey($0) == .work(workID) }) else { return [] }
        let defenses = defenses[StudentWork(studentID: studentID, workID: workID)] ?? []
        let change: SheetChange = if let cell = workCell(defenses) {
            .writeCell(cell.value, note: .set(cell.note), whiteBackground: true, row: row, column: column, sheet: sheet.title)
        } else {
            .writeCell(.empty, note: .clear, whiteBackground: false, row: row, column: column, sheet: sheet.title)
        }
        sheet.model.apply(change)
        sheets[key] = sheet
        return [change]
    }

    /// The sheets a layout of `state` visits, each with its Students by surname: those of the Students' Groups, in
    /// the order of their first Group, then those of `groupSheetTitles` that no Student's Group calls for. A sheet
    /// the app already knows keeps the title it has in the spreadsheet.
    private func visits(_ state: SubjectState) -> [Visit] {
        var known: [String: String] = [:]
        for title in state.groupSheetTitles where known[Self.key(of: title)] == nil { known[Self.key(of: title)] = title }
        for sheet in sheets.values { known[Self.key(of: sheet.title)] = sheet.title }

        let groups = Set(state.students.map(\.group)).sorted { first, second in
            switch first.localizedStandardCompare(second) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: first < second
            }
        }
        // Each Group's title and key worked out once, not once per Student.
        let titles = connection.groupSheetTitles(subject: state.subject.name, groups: groups)
        let keys = titles.mapValues(Self.key(of:))
        var visits: [Visit] = []
        var positions: [String: Int] = [:]
        for group in groups {
            let key = keys[group]!
            guard positions[key] == nil else { continue }
            positions[key] = visits.count
            visits.append(Visit(title: known[key] ?? titles[group]!, students: []))
        }
        for student in sortedBySurname(state.students) {
            visits[positions[keys[student.group]!]!].students.append(student)
        }
        for title in state.groupSheetTitles where positions[Self.key(of: title)] == nil {
            positions[Self.key(of: title)] = visits.count
            visits.append(Visit(title: known[Self.key(of: title)] ?? title, students: []))
        }
        return visits
    }

    /// The changes that bring one Group sheet's block into step with `students` (by surname) and `state`'s Works,
    /// updating `model`. A sheet without Students only loses the rows of the Students who left: its columns stay.
    private func plan(_ model: inout SummaryModel, title sheet: String, students: [Student], state: SubjectState,
                      index: inout StudentWorkIndex) -> [SheetChange] {
        var changes: [SheetChange] = []
        func add(_ change: SheetChange) {
            changes.append(change)
            model.apply(change)
        }
        /// Adds a row step. Sheets refuses to freeze every visible row, so the header rows are frozen right after the
        /// first row below them is inserted, and unfrozen right before the last one goes. Decided from the rows read,
        /// a lower bound of the grid's (trailing empty rows are not read): freezing after an insert is always allowed,
        /// and an unfreeze may come without need, which the next first row puts right. A sheet that has a teacher's
        /// row below the header before its first Student gets no freeze. No request of its own, and nothing in a
        /// layout that keeps rows below the header (a Defense never sends one).
        func addRowStep(_ step: LayoutStep<UUID>) {
            let change = SheetChange(model.sheetStep(step, .rows), .rows, sheet: sheet)
            let headerRows = SummaryLayout.firstStudentRow
            if case .delete = change, model.rows.count == headerRows + 1 { add(.freezeRows(0, sheet: sheet)) }
            let hadOnlyHeaderRows = model.rows.count == headerRows
            add(change)
            if case .insert = change, hadOnlyHeaderRows { add(.freezeRows(GroupSheetStyle.frozenRows, sheet: sheet)) }
        }

        guard !students.isEmpty else {
            for step in SummaryLayout.steps(current: model.rowIDs, target: [UUID]()) {
                addRowStep(step)
            }
            return changes
        }

        func write(_ content: CellContent, row: Int, column: Int) {
            add(.writeCell(content, note: .keep, whiteBackground: false, row: row, column: column, sheet: sheet))
        }
        /// Writes the Student's Work cell from the Defenses still on the phone (value and note); the background
        /// stays the sheet's. Nothing when the Student has no Defense of the Work.
        func refill(row: Int, column: Int, studentID: UUID, workID: UUID) {
            let defenses = index.defenses(state.defenses)[StudentWork(studentID: studentID, workID: workID)] ?? []
            guard let cell = workCell(defenses) else { return }
            add(.writeCell(cell.value, note: .set(cell.note), whiteBackground: false, row: row, column: column, sheet: sheet))
        }

        let target = SummaryTarget(state, students: students)
        let staying = Set(target.students.map(\.id))
        let columnSteps = SummaryLayout.steps(current: model.columnKeys, target: target.columnKeys)
        for step in columnSteps {
            let sheetStep = model.sheetStep(step, .columns)
            add(SheetChange(sheetStep, .columns, sheet: sheet))
            guard case .insert(let key, let column) = sheetStep else { continue }
            write(key.marker, row: 0, column: column)
            switch key {
            case .labTotal:
                // A new Lab Total column holds nothing of the teacher's yet.
                let labColumns = model.labColumns(labIDs: target.labIDs)
                for row in model.appRows {
                    write(.formula(SummaryLayout.labTotalFormula(row: row, labColumns: labColumns)), row: row, column: column)
                }
            case .work(let workID):
                // A Work that comes back gets the cells of its Defenses still on the phone. Rows of Students being
                // added are filled when they are inserted; rows being removed are left alone.
                for row in model.appRows {
                    guard let studentID = model.rowID(row), staying.contains(studentID) else { continue }
                    refill(row: row, column: column, studentID: studentID, workID: workID)
                }
            }
        }

        // Column steps are done, so the Lab Total and Lab columns are where they stay.
        let labTotalColumn = model.labTotalColumn
        let labColumns = model.labColumns(labIDs: target.labIDs)
        var insertedStudents: Set<UUID> = []
        for step in SummaryLayout.steps(current: model.rowIDs, target: target.students.map(\.id)) {
            let sheetStep = model.sheetStep(step, .rows)
            addRowStep(step)
            guard case .insert(let studentID, let row) = sheetStep,
                  let student = target.students.first(where: { $0.id == studentID }) else { continue }
            // One write fills the new (blank) row: ID, Full Name and the Lab Total formula.
            var values = [CellContent](repeating: .empty, count: labTotalColumn + 1)
            values[0] = .id(studentID)
            values[1] = CellContent(text: student.fullName)
            values[labTotalColumn] = .formula(SummaryLayout.labTotalFormula(row: row, labColumns: labColumns))
            add(.writeRow(values, row: row, sheet: sheet))
            insertedStudents.insert(studentID)

            // A Student who arrives (new, back, or from another Group) gets the Work cells of the Defenses still on
            // the phone.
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
        for (row, student) in zip(model.appRows, target.students) {
            update(student.fullName, row: row, column: 1)

            // Only the app's own formula is brought up to date; anything else is the teacher's. Sheets rewrites a
            // formula's references when columns are inserted, deleted or moved, so after any column step the text
            // the model holds may no longer be the sheet's, even when it equals the target: every app formula is
            // written again, except in the rows inserted above, which were written after the column steps.
            let formula = SummaryLayout.labTotalFormula(row: row, labColumns: labColumns)
            let mayBeStale = !columnSteps.isEmpty && !insertedStudents.contains(student.id)
            if case .formula(let existing) = model.content(row: row, column: labTotalColumn),
               SummaryLayout.isAppLabTotalFormula(existing), mayBeStale || existing != formula {
                write(.formula(formula), row: row, column: labTotalColumn)
            }
        }
        return changes
    }

    /// A Student's Work cell from their Defenses of the Work on the phone, in the phone's order: latest value and the
    /// note of every Defense; nil with none.
    private func workCell(_ defenses: [Defense]) -> (value: CellContent, note: String)? {
        let attempts = DefenseRules.attemptNumbers(of: defenses)
        guard let note = DefenseRules.summaryNote(defenses, attempts: attempts, timeZone: timeZone) else { return nil }
        return (DefenseRules.summaryValue(latest: DefenseRules.orderedByRecording(defenses).last), note)
    }

    /// Titles compared as Sheets compares them: ignoring case.
    private static func key(of title: String) -> String {
        title.lowercased()
    }

    /// `GroupSheetLayout.headerRows` as cells.
    private static var headerRows: [[CellContent]] {
        GroupSheetLayout.headerRows.map { $0.map(CellContent.init(text:)) }
    }

    /// A visited sheet's title and its Students by surname; none for a sheet only `groupSheetTitles` calls for.
    private struct Visit {
        let title: String
        var students: [Student]
    }

    /// A sheet as one read gave it: its rows under the title asked for, or missing.
    private enum ReadSheet {
        case rows(title: String, [[CellContent]])
        case missing
    }
}

/// One Group sheet as the app sees it: the title it has in the spreadsheet, its model, and the lists of its last plan.
private struct GroupSheet {
    let title: String
    var model: SummaryModel
    var plannedFor: SheetLists?
}

extension TeacherSession {
    /// `currentState` gives the Subject's state only while it is still connected to `connection`.
    func groupSheets(subjectID: UUID, connection: SpreadsheetConnection) -> GroupSheets {
        GroupSheets(gateway: gateway, connection: connection, timeZone: timeZone, sortedBySurname: surnameSort(subjectID: subjectID)) { [weak self] in
            guard let state = try? self?.subjectState(subjectID), state.subject.connection == connection else { return nil }
            return state
        }
    }

    /// Sorts a list of the Subject's Students by surname through `sortedBySurname(_:subjectID:)`, so a push or a pull
    /// does not sort again the Students the roster has sorted, nor the roster those a pull has.
    func surnameSort(subjectID: UUID) -> ([Student]) -> [Student] {
        { [weak self] students in self?.sortedBySurname(students, subjectID: subjectID) ?? students.sortedBySurname() }
    }
}

/// The lists one Group sheet's layout follows: its Students by surname and the Subject's Works.
private struct SheetLists: Equatable {
    let students: [Student]
    let works: [Work]
}

/// The block a Group sheet's Students and the Subject's Works call for: Labs in Works order, Lab Total, then the
/// Individual Work; Students by surname.
private struct SummaryTarget {
    let columnKeys: [SummaryColumnKey]
    let headers: [String]
    let labIDs: Set<UUID>
    let students: [Student]

    /// `students` are the sheet's Students sorted by surname.
    init(_ state: SubjectState, students: [Student]) {
        let labs = state.works.filter { $0.kind == .lab }
        let individual = state.works.first { $0.kind == .individual }
        columnKeys = labs.map { .work($0.id) } + [.labTotal] + (individual.map { [.work($0.id)] } ?? [])
        headers = labs.map(\.name) + [SummaryLayout.labTotalHeader] + (individual.map { [$0.name] } ?? [])
        labIDs = Set(labs.map(\.id))
        self.students = students
    }
}

/// A Group sheet's cells as read, kept in step with every change planned since. App columns are those from C on
/// whose row 1 holds a `SummaryColumnKey`; app rows are those from row 3 on with a Student ID in column A. Any other
/// column or row is the teacher's, wherever it is.
///
/// Row 1 and column A are parsed once, when the model is made, and kept in step by `apply(_:)`, which parses again
/// only a cell it writes there; queries read the parsed keys and IDs, and the app columns and rows they mark.
private struct SummaryModel {
    /// Rectangular: every row is as wide as the widest.
    private(set) var rows: [[CellContent]]
    /// Column A of each row by the ID rule; nil for a row without a Student ID.
    private var idsByRow: [UUID?]
    /// Row 1 of each column as a key; nil for a column without one.
    private var keysByColumn: [SummaryColumnKey?]
    /// The app's columns, in sheet order.
    private(set) var appColumns: [Int]
    /// The app's rows, in sheet order.
    private(set) var appRows: [Int]

    init(rows: [[CellContent]]) {
        let width = max(rows.map(\.count).max() ?? 0, SummaryLayout.firstWorkColumn)
        self.rows = rows.map { $0 + Array(repeating: .empty, count: width - $0.count) }
        idsByRow = self.rows.map { Self.id(in: $0[0]) }
        keysByColumn = self.rows.first.map { $0.map(Self.key(in:)) } ?? []
        appColumns = Self.marked(keysByColumn, from: SummaryLayout.firstWorkColumn)
        appRows = Self.marked(idsByRow, from: SummaryLayout.firstStudentRow)
    }

    /// The header guard: the hidden ID row and the header row are where the app put them.
    var hasAppHeaders: Bool {
        text(row: 0, column: 0) == "ID" && text(row: 1, column: 1) == "Full Name"
    }

    func content(row: Int, column: Int) -> CellContent {
        rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : .empty
    }

    /// As the sheet shows it; a formula shows as "".
    func text(row: Int, column: Int) -> String {
        content(row: row, column: column).displayedText
    }

    /// Row 1 of `column`; nil for the teacher's column.
    func columnKey(_ column: Int) -> SummaryColumnKey? {
        keysByColumn.indices.contains(column) ? keysByColumn[column] : nil
    }

    /// The Student ID in column A of `row` by the ID rule; nil for the teacher's row.
    func rowID(_ row: Int) -> UUID? {
        idsByRow.indices.contains(row) ? idsByRow[row] : nil
    }

    var columnKeys: [SummaryColumnKey] { appColumns.compactMap(columnKey) }
    var rowIDs: [UUID] { appRows.compactMap(rowID) }

    /// Only valid once the column steps are done; Lab Total is always among the target columns.
    var labTotalColumn: Int { appColumns.first { columnKey($0) == .labTotal }! }

    /// The Lab columns as they stand now, from the first to the last; nil when there are none. Column steps move
    /// them, row steps do not.
    func labColumns(labIDs: Set<UUID>) -> ClosedRange<Int>? {
        let labColumns = appColumns.filter { column in
            if case .work(let id) = columnKey(column) { labIDs.contains(id) } else { false }
        }
        return labColumns.first.map { $0...labColumns.last! }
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

    /// Updates the cells, keys, IDs and app columns and rows as the sheet will be once `change` is applied.
    mutating func apply(_ change: SheetChange) {
        switch change {
        case .insert(.columns, let index, _):
            for row in rows.indices { rows[row].insert(.empty, at: index) }
            keysByColumn.insert(nil, at: index)
        case .insert(.rows, let index, _):
            rows.insert(Array(repeating: .empty, count: rows[0].count), at: index)
            idsByRow.insert(nil, at: index)
        case .delete(.columns, let index, _):
            for row in rows.indices { rows[row].remove(at: index) }
            keysByColumn.remove(at: index)
        case .delete(.rows, let index, _):
            rows.remove(at: index)
            idsByRow.remove(at: index)
        case .move(.columns, let from, let to, _):
            for row in rows.indices { rows[row].insert(rows[row].remove(at: from), at: to) }
            keysByColumn.insert(keysByColumn.remove(at: from), at: to)
        case .move(.rows, let from, let to, _):
            rows.insert(rows.remove(at: from), at: to)
            idsByRow.insert(idsByRow.remove(at: from), at: to)
        case .writeRow(let values, let row, _):
            for (column, content) in values.enumerated() { set(content, row: row, column: column) }
        case .writeCell(let content, _, _, let row, let column, _):
            set(content, row: row, column: column)
        case .restyle, .freezeRows:
            break
        }
        // An insert, delete or move shifts the indices after it: found again, at the cost of the change itself.
        switch change {
        case .insert(.columns, _, _), .delete(.columns, _, _), .move(.columns, _, _, _):
            appColumns = Self.marked(keysByColumn, from: SummaryLayout.firstWorkColumn)
        case .insert(.rows, _, _), .delete(.rows, _, _), .move(.rows, _, _, _):
            appRows = Self.marked(idsByRow, from: SummaryLayout.firstStudentRow)
        case .writeRow, .writeCell, .restyle, .freezeRows:
            break
        }
    }

    /// Writes one cell, parsing it again when it is in row 1 or column A.
    private mutating func set(_ content: CellContent, row: Int, column: Int) {
        rows[row][column] = content
        if row == 0 {
            keysByColumn[column] = Self.key(in: content)
            if column >= SummaryLayout.firstWorkColumn { Self.mark(column, keysByColumn[column] != nil, in: &appColumns) }
        }
        if column == 0 {
            idsByRow[row] = Self.id(in: content)
            if row >= SummaryLayout.firstStudentRow { Self.mark(row, idsByRow[row] != nil, in: &appRows) }
        }
    }

    /// The indices from `start` on whose parsed key or ID is not nil.
    private static func marked<Value>(_ parsed: [Value?], from start: Int) -> [Int] {
        parsed.indices.dropFirst(start).filter { parsed[$0] != nil }
    }

    /// Adds `index` to the sorted `indices` when `isMarked`, removes it otherwise.
    private static func mark(_ index: Int, _ isMarked: Bool, in indices: inout [Int]) {
        let position = indices.firstIndex { $0 >= index } ?? indices.endIndex
        let isPresent = position < indices.endIndex && indices[position] == index
        if isMarked, !isPresent {
            indices.insert(index, at: position)
        } else if !isMarked, isPresent {
            indices.remove(at: position)
        }
    }

    private static func key(in content: CellContent) -> SummaryColumnKey? {
        SummaryColumnKey(sheetCell: content.displayedText)
    }

    private static func id(in content: CellContent) -> UUID? {
        UUID(sheetCell: content.displayedText)
    }
}

private extension SheetChange {
    var isInsert: Bool {
        if case .insert = self { true } else { false }
    }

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
