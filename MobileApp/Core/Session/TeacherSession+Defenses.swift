import Foundation

enum QuestionSource: Equatable {
    case prepared(UUID)
    /// Typed during a Defense: also joins the Work's Prepared Questions unless one has the same text.
    case typed(String)
    /// Recorded by its text only; never adds a Prepared Question. For a saved Defense's own questions.
    case asked(String)
}

struct AskedQuestionInput: Equatable {
    var source: QuestionSource
    var result: AnswerResult
}

/// A recorded Defense as the teacher sees it.
struct DefenseRecord: Identifiable, Equatable {
    let id: UUID
    let studentID: UUID
    /// A removed Student's (`isStudentListed` false) is the name the phone kept, empty when it kept none (removed
    /// before version 2).
    let studentName: String
    let isStudentListed: Bool
    let workID: UUID
    /// "YYYY-MM-DD"
    let date: String
    let attempt: Int
    let recordedAt: Date
    /// What this Defense puts in the Summary cell: its Grade, or "answered/asked", or the rounded score average.
    let value: String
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
        return DefenseRules.orderedByRecording(since).reversed().map { record(of: $0, in: state) }
    }

    /// Every earlier Defense of the Student on the Work in the Subject, oldest first. Needs no pair: an editor whose
    /// Work a pull removed still lists them.
    func previousDefenses(subjectID: UUID, studentID: UUID, workID: UUID) -> [DefenseRecord] {
        guard let state = try? subjectState(subjectID) else { return [] }
        let defenses = state.defenses.filter { $0.studentID == studentID && $0.workID == workID }
        return DefenseRules.orderedByRecording(defenses).map { record(of: $0, in: state) }
    }

    /// Saves a Defense of the Student on the Subject's Work and queues its Journal row and Summary cell. Needs no
    /// pair. Typed questions become Prepared Questions of the Work unless it already has one with the same text.
    func recordDefense(subjectID: UUID, workID: UUID, studentID: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord {
        let state = try subjectState(subjectID)
        try checkStillListed(studentID: studentID, workID: workID, in: state)
        let (asked, added) = try askedQuestions(questions, grade: grade, workID: workID, in: state)

        let defense = Defense(id: UUID(), studentID: studentID, workID: workID, recordedAt: now(), askedQuestions: asked, grade: grade, note: note)
        let operations = added.map { OutboxOperation.upsertQuestion($0.id) }
            + [.upsertJournal(defense.id), .refreshSummaryCell(studentID: studentID, workID: workID)]
        commitAndPush(subjectID: subjectID, operations) {
            $0.questions += added
            $0.defenses.append(defense)
        }
        return record(of: defense, in: try subjectState(subjectID))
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
        commitAndPush(subjectID: subjectID, operations) { state in
            state.questions += added
            if let index = state.defenses.firstIndex(where: { $0.id == id }) { state.defenses[index] = defense }
        }
        return record(of: defense, in: try subjectState(subjectID))
    }

    /// Removes a Defense and its Journal row; the Student's other Defenses of the Work are renumbered. Refused,
    /// like an edit, while the Work is gone from the list, since the renumbered Journal rows could not be written.
    /// A Defense whose Student was removed queues only its Journal row's removal: the Student's other Defenses
    /// cannot be written without the Student, so they are not renumbered. The Student's last Defense takes their
    /// kept name with it.
    func deleteDefense(id: UUID) async throws {
        let (subjectID, defense) = try defenseLocation(id)
        let state = try subjectState(subjectID)
        guard state.works.contains(where: { $0.id == defense.workID }) else { throw TeacherSessionError.unknownWork }
        guard state.students.contains(where: { $0.id == defense.studentID }) else {
            commitAndPush(subjectID: subjectID, [.deleteJournal(id)]) {
                $0.defenses.removeAll { $0.id == id }
                $0.keepRemovedStudents()
            }
            return
        }
        let remaining = state.defenses.filter {
            $0.id != id && $0.studentID == defense.studentID && $0.workID == defense.workID
        }
        let operations = [OutboxOperation.deleteJournal(id)]
            + DefenseRules.orderedByRecording(remaining).map { .upsertJournal($0.id) }
            + [.refreshSummaryCell(studentID: defense.studentID, workID: defense.workID)]
        commitAndPush(subjectID: subjectID, operations) { $0.defenses.removeAll { $0.id == id } }
    }

    // MARK: Journal

    /// The Journal row of a Defense as it is now, or nil when the Defense, its Student or its Work is gone.
    func journalRow(defenseID: UUID, in state: SubjectState) -> [CellContent]? {
        guard let defense = state.defenses.first(where: { $0.id == defenseID }),
              let student = state.students.first(where: { $0.id == defense.studentID }),
              let work = state.works.first(where: { $0.id == defense.workID }) else { return nil }
        let record = record(of: defense, in: state)
        let questions = DefenseRules.questionLines(defense.askedQuestions)
        let comments = DefenseRules.noteLines(defense.note).map { "• \($0)" }
        return [
            .id(defense.id), .text(record.date), .id(student.id), .text(student.fullName),
            .text(student.group), student.subgroup.map(CellContent.text) ?? .empty, .text(work.name),
            .number(Double(record.attempt)), defense.grade.map { .number(Double($0)) } ?? .empty,
            DefenseRules.answeredSummary(of: defense.askedQuestions),
            questions.isEmpty ? .empty : .text(questions.joined(separator: "\n")),
            comments.isEmpty ? .empty : .text(comments.joined(separator: "\n")),
        ]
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
            case .asked(let raw):
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TeacherSessionError.emptyQuestion }
                asked.append(AskedQuestion(text: text, result: input.result))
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

    private func record(of defense: Defense, in state: SubjectState) -> DefenseRecord {
        let (student, isListed) = state.defenseStudent(defense.studentID)
        let sameStudentAndWork = state.defenses.filter { $0.studentID == defense.studentID && $0.workID == defense.workID }
        return record(of: defense, student: student, isStudentListed: isListed,
                      attempt: DefenseRules.attemptNumbers(of: sameStudentAndWork)[defense.id] ?? 1)
    }

    /// `student` and `isStudentListed` as `SubjectState.defenseStudent` gives them; `attempt` the Defense's number
    /// among the Student's Defenses of the Work.
    func record(of defense: Defense, student: Student?, isStudentListed: Bool, attempt: Int) -> DefenseRecord {
        DefenseRecord(
            id: defense.id, studentID: defense.studentID, studentName: student?.fullName ?? "", isStudentListed: isStudentListed,
            workID: defense.workID,
            date: DefenseRules.day(defense.recordedAt, in: timeZone), attempt: attempt,
            recordedAt: defense.recordedAt, value: summaryText(of: defense),
            askedQuestions: defense.askedQuestions, grade: defense.grade, note: defense.note
        )
    }

    /// What the Defense puts in the Summary cell, as text.
    func summaryText(of defense: Defense) -> String {
        switch DefenseRules.summaryValue(latest: defense) {
        // Exact: the Summary number is always whole (a Grade, or `answeredSummary`'s rounded score average).
        case .number(let number): String(Int(number))
        case .text(let text): text
        case .empty, .formula: ""
        }
    }
}

extension SubjectState {
    /// The Student a Defense names, and whether they are listed. A removed Student is as the phone kept them, nil
    /// when it kept nothing of them (removed before version 2).
    func defenseStudent(_ id: UUID) -> (student: Student?, isListed: Bool) {
        if let listed = students.first(where: { $0.id == id }) { return (listed, true) }
        return (removedStudents.first { $0.id == id }, false)
    }
}
