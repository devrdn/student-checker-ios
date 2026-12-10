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

    /// The Questions sheet's header as the app wrote it before the Work column took names: rewritten by the next pull.
    private static let oldQuestionsHeader = ["ID", "Work ID", "Text"]

    /// Replaces the Subject's Students, Works and Prepared Questions with what the spreadsheet holds,
    /// writing IDs for hand-added rows back into it, then lays out the Group sheets for them. The Questions sheet's rows
    /// the app cannot use replace the Subject's `skippedQuestionRows` along with the lists, and the Group sheets with
    /// Students its `groupSheetTitles`. A Student the spreadsheet no longer lists is kept among the removed Students
    /// while the phone holds Defenses of theirs; one it lists again leaves them. Throws `sheetLayoutDamaged`, writing
    /// nothing into the Group sheets, when the header rows of one of them are not where the app put them. A pull that
    /// got as far as replacing the lists is recorded in `lastPulls`.
    /// Call only while holding `syncGate`.
    func pullLists(subjectID: UUID) async throws {
        guard let connection = try subjectState(subjectID).subject.connection else { throw TeacherSessionError.notConnected }
        let spreadsheet = connection.spreadsheetID

        let studentsSheet = IDKeyedSheet(.students, in: connection)
        let worksSheet = IDKeyedSheet(.works, in: connection)
        let questionsSheet = IDKeyedSheet(.questions, in: connection)
        let read = try await gateway.readRows(sheets: [studentsSheet.title, worksSheet.title, questionsSheet.title], in: spreadsheet)
        let studentRows = studentsSheet.dataRows(read[0])
        let workRows = worksSheet.dataRows(read[1])
        let questionRows = questionsSheet.dataRows(read[2])

        var studentClaims = IDClaims(sheet: studentsSheet)
        var workClaims = IDClaims(sheet: worksSheet)
        var questionClaims = IDClaims(sheet: questionsSheet)
        let students = StudentsSheet.decode(studentRows, claims: &studentClaims)
        let works = WorksSheet.decode(workRows, claims: &workClaims)
        let (questions, skippedQuestions) = QuestionsSheet.decode(questionRows, works: works, claims: &questionClaims)

        // IDs for hand-added rows go back in one request, with the Questions header of an older version of the app;
        // the lists are replaced only if it succeeds.
        var claimed = studentClaims.changes + workClaims.changes + questionClaims.changes
        if read[2].first == Self.oldQuestionsHeader, let header = SheetKind.questions.headerRows.first {
            claimed.append(.writeRow(header.map(CellContent.text), row: 0, sheet: questionsSheet.title))
        }
        if !claimed.isEmpty {
            try await gateway.batchUpdate(claimed, in: spreadsheet)
        }

        // The working copy may have changed during the awaits above: only replace the lists, and not at all if
        // a list was changed on the phone meanwhile (the change would be lost; the next sync pushes it, then pulls).
        guard var state = try? subjectState(subjectID), state.outbox.isEmpty else { return }
        state.students = students
        state.works = works
        state.questions = questions

        // The Group sheets' layout for the new lists goes in requests of its own (the new sheets, then the changes),
        // before the lists are replaced, so that a failure leaves them as they were and the next pull does the whole
        // job again.
        let proposed = state
        // Deliberately the state before it is committed, unlike Push's `groupSheets(subjectID:connection:)`, which
        // reads the working copy: the layout must match the lists about to be committed, not those they replace.
        var groupSheets = GroupSheets(gateway: gateway, connection: connection, timeZone: timeZone,
                                      sortedBySurname: surnameSort(subjectID: subjectID)) { proposed }
        var index = StudentWorkIndex()
        let layout = try await groupSheets.layOutChanges(index: &index)
        try await gateway.addSheets(layout.newSheets, in: spreadsheet)
        if !layout.changes.isEmpty {
            try await gateway.batchUpdate(layout.changes, in: spreadsheet)
        }

        guard (try? subjectState(subjectID))?.outbox.isEmpty == true else { return }
        commit {
            let index = $0.indexOfSubject(subjectID)
            let listed = $0.subjects[index].students
            $0.subjects[index].students = students
            $0.subjects[index].works = works
            $0.subjects[index].questions = questions
            $0.subjects[index].keepRemovedStudents(formerlyListed: listed)
            if $0.subjects[index].subject.connection == connection {
                $0.subjects[index].groupSheetTitles = layout.sheetTitles
            }
        }
        // Not for a Subject disconnected or connected elsewhere during the awaits: `disconnect` cleared its rows.
        if isSubject(subjectID, connectedTo: connection) {
            setSkippedQuestionRows(skippedQuestions, subjectID: subjectID)
        }
        lastPulls[subjectID] = now()
    }
}
