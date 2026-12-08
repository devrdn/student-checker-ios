import Foundation

/// Reading the teacher's lists from the Subject Spreadsheet, which is the master copy for them.
extension TeacherSession {
    func groups(subjectID: UUID) -> [String] {
        Array(Set(students(subjectID: subjectID).map(\.group))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func subgroups(subjectID: UUID, group: String) -> [String] {
        let names = students(subjectID: subjectID).filter { $0.group == group }.compactMap(\.subgroup)
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func works(subjectID: UUID) -> [Work] {
        (try? subjectState(subjectID))?.works ?? []
    }

    func preparedQuestions(subjectID: UUID, workID: UUID) -> [PreparedQuestion] {
        ((try? subjectState(subjectID))?.questions ?? []).filter { $0.workID == workID }
    }

    /// Replaces the Subject's Students, Works and Prepared Questions with what the spreadsheet holds,
    /// writing IDs for hand-added rows back into it, then lays out the Summary for them. Ends the pair if its
    /// Work is gone.
    /// Call only while holding `syncGate`.
    func pullLists(subjectID: UUID) async throws {
        guard let connection = try subjectState(subjectID).subject.connection else { throw TeacherSessionError.notConnected }
        let spreadsheet = connection.spreadsheetID

        let students = try await pullStudents(connection, spreadsheet)
        let works = try await pullWorks(connection, spreadsheet)
        let questions = try await pullQuestions(connection, spreadsheet, works: works)

        // The working copy may have changed during the awaits above: only replace the lists, and not at all if
        // a list was changed on the phone meanwhile (the change would be lost; the next sync pushes it, then pulls).
        guard (try? subjectState(subjectID))?.outbox.isEmpty == true else { return }
        commit {
            let index = $0.indexOfSubject(subjectID)
            $0.subjects[index].students = students
            $0.subjects[index].works = works
            $0.subjects[index].questions = questions
            // A pair on a Work the teacher removed can record nothing more.
            if let pair = $0.pair, pair.subjectID == subjectID, !works.contains(where: { $0.id == pair.workID }) {
                $0.pair = nil
            }
        }
        try await reconcileSummary(subjectID: subjectID)
    }

    // MARK: Sheets

    private func dataRows(_ kind: SheetKind, _ connection: SpreadsheetConnection, _ spreadsheet: SpreadsheetID) async throws -> [(row: Int, cells: [String])] {
        let rows = try await gateway.readRows(sheet: connection.title(of: kind), in: spreadsheet)
        return rows.enumerated().dropFirst().map { index, cells in (index, cells) }
    }

    private func pullStudents(_ connection: SpreadsheetConnection, _ spreadsheet: SpreadsheetID) async throws -> [Student] {
        var seen = Set<UUID>()
        var students: [Student] = []
        for (row, cells) in try await dataRows(.students, connection, spreadsheet) {
            let name = normalizedName(cells.cell(1))
            guard !name.isEmpty else { continue }
            let id = try await claimID(cells.cell(0), seen: &seen, row: row, sheet: connection.title(of: .students), spreadsheet)
            let subgroup = normalizedName(cells.cell(3))
            students.append(Student(id: id, fullName: name, group: normalizedName(cells.cell(2)), subgroup: subgroup.isEmpty ? nil : subgroup))
        }
        return students
    }

    private func pullWorks(_ connection: SpreadsheetConnection, _ spreadsheet: SpreadsheetID) async throws -> [Work] {
        var seen = Set<UUID>()
        var works: [Work] = []
        for (row, cells) in try await dataRows(.works, connection, spreadsheet) {
            let name = normalizedName(cells.cell(1))
            guard !name.isEmpty else { continue }
            let kind: WorkKind = normalizedName(cells.cell(2)).caseInsensitiveCompare("individual") == .orderedSame ? .individual : .lab
            if kind == .individual, works.contains(where: { $0.kind == .individual }) { continue }
            let id = try await claimID(cells.cell(0), seen: &seen, row: row, sheet: connection.title(of: .works), spreadsheet)
            works.append(Work(id: id, name: name, kind: kind))
        }
        return works
    }

    private func pullQuestions(_ connection: SpreadsheetConnection, _ spreadsheet: SpreadsheetID, works: [Work]) async throws -> [PreparedQuestion] {
        let title = connection.title(of: .questions)
        var seen = Set<UUID>()
        var questions: [PreparedQuestion] = []
        for (row, cells) in try await dataRows(.questions, connection, spreadsheet) {
            let text = cells.cell(2).trimmingCharacters(in: .whitespacesAndNewlines)
            let workCell = normalizedName(cells.cell(1))
            let work = UUID(sheetCell: workCell).flatMap { id in works.first { $0.id == id } }
                ?? works.first { $0.name.caseInsensitiveCompare(workCell) == .orderedSame }
            guard !text.isEmpty, let work else { continue }

            let existing = UUID(sheetCell: cells.cell(0)).flatMap { seen.contains($0) ? nil : $0 }
            let id = existing ?? UUID()
            seen.insert(id)
            // Retyped IDs stay as typed: column A is written only for a new ID, column B only when it does not hold the Work's ID.
            if existing == nil {
                try await gateway.writeCell(.id(id), note: .keep, whiteBackground: false, row: row, column: 0, sheet: title, in: spreadsheet)
            }
            if UUID(sheetCell: workCell) != work.id {
                try await gateway.writeCell(.id(work.id), note: .keep, whiteBackground: false, row: row, column: 1, sheet: title, in: spreadsheet)
            }
            questions.append(PreparedQuestion(id: id, workID: work.id, text: text))
        }
        return questions
    }

    /// The ID in a row's first cell if it is a UUID not used by an earlier row; otherwise a new one, written back.
    private func claimID(_ cell: String, seen: inout Set<UUID>, row: Int, sheet: String, _ spreadsheet: SpreadsheetID) async throws -> UUID {
        if let id = UUID(sheetCell: cell), !seen.contains(id) {
            seen.insert(id)
            return id
        }
        let id = UUID()
        try await gateway.updateRow([.id(id)], at: row, sheet: sheet, in: spreadsheet)
        seen.insert(id)
        return id
    }
}

private extension Array where Element == String {
    /// A missing cell reads as "".
    func cell(_ index: Int) -> String { index < count ? self[index] : "" }
}
