import Foundation

enum QuestionSource: Equatable {
    case prepared(UUID)
    case typed(String)
}

struct AskedQuestionInput: Equatable {
    var source: QuestionSource
    var result: AnswerResult
}

/// A recorded Defense as the teacher sees it.
struct DefenseRecord: Identifiable, Equatable {
    let id: UUID
    let studentID: UUID
    let studentName: String
    let workID: UUID
    /// "YYYY-MM-DD"
    let date: String
    let attempt: Int
    let askedQuestions: [AskedQuestion]
    let grade: Int?
    let note: String
}

/// Taking a pair: choosing a Group (or Subgroup) and a Work, then recording Defenses to the Journal.
extension TeacherSession {
    var pair: Pair? { copy.pair }

    func startPair(subjectID: UUID, group: String, subgroup: String?, workID: UUID) throws {
        let state = try subjectState(subjectID)
        guard state.works.contains(where: { $0.id == workID }) else { throw TeacherSessionError.unknownWork }
        let pair = Pair(subjectID: subjectID, group: group, subgroup: subgroup, workID: workID, startedAt: now())
        commit { $0.pair = pair }
    }

    func endPair() {
        commit { $0.pair = nil }
    }

    /// The pair's Work's Defenses recorded since the pair started, newest first.
    func pairDefenses() -> [DefenseRecord] {
        guard let pair, let state = try? subjectState(pair.subjectID) else { return [] }
        let since = state.defenses.filter { $0.workID == pair.workID && $0.recordedAt >= pair.startedAt }
        return DefenseRules.orderedByRecording(since).reversed().compactMap { record(of: $0, in: state) }
    }

    /// Every earlier Defense of the Student on the Work, oldest first.
    func previousDefenses(studentID: UUID, workID: UUID) -> [DefenseRecord] {
        guard let pair, let state = try? subjectState(pair.subjectID) else { return [] }
        let defenses = state.defenses.filter { $0.studentID == studentID && $0.workID == workID }
        return DefenseRules.orderedByRecording(defenses).compactMap { record(of: $0, in: state) }
    }

    /// Saves a Defense of the Student on the pair's Work and queues its Journal row and Summary cell. Typed
    /// questions become Prepared Questions of the Work unless it already has one with the same text.
    func recordDefense(studentID: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord {
        guard let pair else { throw TeacherSessionError.noPair }
        let state = try subjectState(pair.subjectID)
        try checkStillListed(studentID: studentID, workID: pair.workID, in: state)
        let (asked, added) = try askedQuestions(questions, grade: grade, workID: pair.workID, in: state)

        let defense = Defense(id: UUID(), studentID: studentID, workID: pair.workID, recordedAt: now(), askedQuestions: asked, grade: grade, note: note)
        let operations = added.map { OutboxOperation.upsertQuestion($0.id) }
            + [.upsertJournal(defense.id), .refreshSummaryCell(studentID: studentID, workID: pair.workID)]
        await commitAndPush(subjectID: pair.subjectID, operations) {
            $0.questions += added
            $0.defenses.append(defense)
        }
        guard let recorded = record(of: defense, in: try subjectState(pair.subjectID)) else { throw TeacherSessionError.unknownStudent }
        return recorded
    }

    /// Replaces a Defense's questions, Grade and Note, keeping its Student, Work and time; checked like
    /// `recordDefense`. Needs no pair.
    func updateDefense(id: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord {
        let (subjectID, original) = try defenseLocation(id)
        let state = try subjectState(subjectID)
        try checkStillListed(studentID: original.studentID, workID: original.workID, in: state)
        let (asked, added) = try askedQuestions(questions, grade: grade, workID: original.workID, in: state)

        var defense = original
        defense.askedQuestions = asked
        defense.grade = grade
        defense.note = note
        let operations = added.map { OutboxOperation.upsertQuestion($0.id) }
            + [.upsertJournal(id), .refreshSummaryCell(studentID: defense.studentID, workID: defense.workID)]
        await commitAndPush(subjectID: subjectID, operations) { state in
            state.questions += added
            if let index = state.defenses.firstIndex(where: { $0.id == id }) { state.defenses[index] = defense }
        }
        guard let updated = record(of: defense, in: try subjectState(subjectID)) else { throw TeacherSessionError.unknownStudent }
        return updated
    }

    /// Removes a Defense and its Journal row; the Student's other Defenses of the Work are renumbered. Refused,
    /// like an edit, while the Student or the Work is gone from the lists, since the renumbered Journal rows could
    /// not be written.
    func deleteDefense(id: UUID) async throws {
        let (subjectID, defense) = try defenseLocation(id)
        let state = try subjectState(subjectID)
        try checkStillListed(studentID: defense.studentID, workID: defense.workID, in: state)
        let remaining = state.defenses.filter {
            $0.id != id && $0.studentID == defense.studentID && $0.workID == defense.workID
        }
        let operations = [OutboxOperation.deleteJournal(id)]
            + DefenseRules.orderedByRecording(remaining).map { .upsertJournal($0.id) }
            + [.refreshSummaryCell(studentID: defense.studentID, workID: defense.workID)]
        await commitAndPush(subjectID: subjectID, operations) { $0.defenses.removeAll { $0.id == id } }
    }

    // MARK: Journal

    /// The Journal row of a Defense as it is now, or nil when the Defense, its Student or its Work is gone.
    func journalRow(defenseID: UUID, in state: SubjectState) -> [CellContent]? {
        guard let defense = state.defenses.first(where: { $0.id == defenseID }),
              let record = record(of: defense, in: state),
              let student = state.students.first(where: { $0.id == defense.studentID }),
              let work = state.works.first(where: { $0.id == defense.workID }) else { return nil }
        let questions = DefenseRules.questionLines(defense.askedQuestions)
        let comments = DefenseRules.noteLines(defense.note).map { "• \($0)" }
        return [
            .text(defense.id.uuidString), .text(record.date), .text(student.id.uuidString), .text(student.fullName),
            .text(student.group), student.subgroup.map(CellContent.text) ?? .empty, .text(work.name),
            .number(Double(record.attempt)), defense.grade.map { .number(Double($0)) } ?? .empty,
            DefenseRules.answeredSummary(of: defense.askedQuestions),
            questions.isEmpty ? .empty : .text(questions.joined(separator: "\n")),
            comments.isEmpty ? .empty : .text(comments.joined(separator: "\n")),
        ]
    }

    // MARK: Summary

    /// A Student's Work cell in the Summary as it is now: the latest Defense's value and a note listing every
    /// Defense; nil when the Student has no Defense of the Work.
    func summaryCell(studentID: UUID, workID: UUID, in state: SubjectState) -> (value: CellContent, note: String)? {
        let defenses = state.defenses.filter { $0.studentID == studentID && $0.workID == workID }
        let attempts = DefenseRules.attemptNumbers(of: defenses)
        guard let note = DefenseRules.summaryNote(defenses, attempts: attempts, timeZone: timeZone) else { return nil }
        return (DefenseRules.summaryValue(latest: DefenseRules.orderedByRecording(defenses).last), note)
    }

    // MARK: Helpers

    /// The Subject holding the Defense, and the Defense.
    private func defenseLocation(_ id: UUID) throws -> (subjectID: UUID, defense: Defense) {
        for state in copy.subjects {
            if let defense = state.defenses.first(where: { $0.id == id }) { return (state.subject.id, defense) }
        }
        throw TeacherSessionError.unknownDefense
    }

    /// A Defense is recorded, edited or deleted only while its Student and Work are in the Subject's lists:
    /// otherwise its Journal row cannot be written. A pull that removes them leaves their Defenses as they are.
    private func checkStillListed(studentID: UUID, workID: UUID, in state: SubjectState) throws {
        guard state.students.contains(where: { $0.id == studentID }) else { throw TeacherSessionError.unknownStudent }
        guard state.works.contains(where: { $0.id == workID }) else { throw TeacherSessionError.unknownWork }
    }

    /// The Asked Questions for `inputs`, and the Prepared Questions the typed ones add to the Work. Checks the
    /// Grade and every score.
    private func askedQuestions(_ inputs: [AskedQuestionInput], grade: Int?, workID: UUID, in state: SubjectState) throws -> (asked: [AskedQuestion], added: [PreparedQuestion]) {
        if let grade, !(1...10).contains(grade) { throw TeacherSessionError.invalidGrade }
        var known = state.questions.filter { $0.workID == workID }
        var added: [PreparedQuestion] = []
        var asked: [AskedQuestion] = []
        for input in inputs {
            if case .score(let score) = input.result, !(1...10).contains(score) { throw TeacherSessionError.invalidScore }
            switch input.source {
            case .prepared(let id):
                guard let question = known.first(where: { $0.id == id }) else { throw TeacherSessionError.unknownQuestion }
                asked.append(AskedQuestion(text: question.text, result: input.result))
            case .typed(let raw):
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TeacherSessionError.emptyQuestion }
                if !known.contains(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame }) {
                    let question = PreparedQuestion(id: UUID(), workID: workID, text: text)
                    known.append(question)
                    added.append(question)
                }
                asked.append(AskedQuestion(text: text, result: input.result))
            }
        }
        return (asked, added)
    }

    private func record(of defense: Defense, in state: SubjectState) -> DefenseRecord? {
        guard let student = state.students.first(where: { $0.id == defense.studentID }) else { return nil }
        let sameStudentAndWork = state.defenses.filter { $0.studentID == defense.studentID && $0.workID == defense.workID }
        return DefenseRecord(
            id: defense.id, studentID: defense.studentID, studentName: student.fullName, workID: defense.workID,
            date: DefenseRules.day(defense.recordedAt, in: timeZone),
            attempt: DefenseRules.attemptNumbers(of: sameStudentAndWork)[defense.id] ?? 1,
            askedQuestions: defense.askedQuestions, grade: defense.grade, note: defense.note
        )
    }
}
