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
    /// Work is gone. A Student the spreadsheet no longer lists is kept among the removed Students while the phone
    /// holds Defenses of theirs; one it lists again leaves them. Throws `summaryLayoutDamaged`, writing nothing into
    /// the Summary, when its header rows are not where the app put them.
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
        let questions = QuestionsSheet.decode(questionRows, works: works, claims: &questionClaims)

        // IDs for hand-added rows go back in one request; the lists are replaced only if it succeeds.
        let claimed = studentClaims.changes + workClaims.changes + questionClaims.changes
        if !claimed.isEmpty {
            try await gateway.batchUpdate(claimed, in: spreadsheet)
        }

        // The working copy may have changed during the awaits above: only replace the lists, and not at all if
        // a list was changed on the phone meanwhile (the change would be lost; the next sync pushes it, then pulls).
        guard var state = try? subjectState(subjectID), state.outbox.isEmpty else { return }
        state.students = students
        state.works = works
        state.questions = questions

        // The Summary's layout for the new lists goes in one request of its own, before the lists are replaced, so
        // that a failure leaves them as they were and the next pull does the whole job again.
        let proposed = state
        // Deliberately the state before it is committed, unlike Push's `summarySheet(subjectID:connection:)`, which
        // reads the working copy: the layout must match the lists about to be committed, not those they replace.
        var summary = SummarySheet(gateway: gateway, connection: connection, timeZone: timeZone) { proposed }
        var index = StudentWorkIndex()
        let layout = try await summary.layOutChanges(index: &index)
        if !layout.isEmpty {
            try await gateway.batchUpdate(layout, in: spreadsheet)
        }

        guard (try? subjectState(subjectID))?.outbox.isEmpty == true else { return }
        commit {
            let index = $0.indexOfSubject(subjectID)
            let listed = $0.subjects[index].students
            $0.subjects[index].students = students
            $0.subjects[index].works = works
            $0.subjects[index].questions = questions
            $0.subjects[index].keepRemovedStudents(formerlyListed: listed)
            // A pair on a Work the teacher removed can record nothing more.
            if let pair = $0.pair, pair.subjectID == subjectID, !works.contains(where: { $0.id == pair.workID }) {
                $0.pair = nil
            }
        }
    }
}
