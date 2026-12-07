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
        try commit { $0.pair = pair }
    }

    func endPair() {
        try? commit { $0.pair = nil }
    }

    /// The pair's Work's Defenses recorded since the pair started, newest first.
    func pairDefenses() -> [DefenseRecord] {
        guard let pair, let state = try? subjectState(pair.subjectID) else { return [] }
        let since = state.defenses.filter { $0.workID == pair.workID && $0.recordedAt >= pair.startedAt }
        return orderedByRecording(since).reversed().compactMap { record(of: $0, in: state) }
    }

    /// Every earlier Defense of the Student on the Work, oldest first.
    func previousDefenses(studentID: UUID, workID: UUID) -> [DefenseRecord] {
        guard let pair, let state = try? subjectState(pair.subjectID) else { return [] }
        let defenses = state.defenses.filter { $0.studentID == studentID && $0.workID == workID }
        return orderedByRecording(defenses).compactMap { record(of: $0, in: state) }
    }

    /// Saves a Defense of the Student on the pair's Work and queues its Journal row. Typed questions
    /// become Prepared Questions of the Work unless it already has one with the same text.
    func recordDefense(studentID: UUID, questions: [AskedQuestionInput], grade: Int?, note: String) async throws -> DefenseRecord {
        guard let pair else { throw TeacherSessionError.noPair }
        let state = try subjectState(pair.subjectID)
        guard state.students.contains(where: { $0.id == studentID }) else { throw TeacherSessionError.unknownStudent }
        if let grade, !(1...10).contains(grade) { throw TeacherSessionError.invalidGrade }

        var known = state.questions.filter { $0.workID == pair.workID }
        var added: [PreparedQuestion] = []
        var asked: [AskedQuestion] = []
        for input in questions {
            if case .score(let score) = input.result, !(1...10).contains(score) { throw TeacherSessionError.invalidScore }
            switch input.source {
            case .prepared(let id):
                guard let question = known.first(where: { $0.id == id }) else { throw TeacherSessionError.unknownQuestion }
                asked.append(AskedQuestion(text: question.text, result: input.result))
            case .typed(let raw):
                let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw TeacherSessionError.emptyQuestion }
                if !known.contains(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame }) {
                    let question = PreparedQuestion(id: UUID(), workID: pair.workID, text: text)
                    known.append(question)
                    added.append(question)
                }
                asked.append(AskedQuestion(text: text, result: input.result))
            }
        }

        let defense = Defense(id: UUID(), studentID: studentID, workID: pair.workID, recordedAt: now(), askedQuestions: asked, grade: grade, note: note)
        let operations = added.map { OutboxOperation.upsertQuestion($0.id) } + [.upsertJournal(defense.id)]
        try await commitAndPush(subjectID: pair.subjectID, operations) {
            $0.questions += added
            $0.defenses.append(defense)
        }
        guard let recorded = record(of: defense, in: try subjectState(pair.subjectID)) else { throw TeacherSessionError.unknownStudent }
        return recorded
    }

    // MARK: Journal

    /// The Journal row of a Defense as it is now, or nil when the Defense, its Student or its Work is gone.
    func journalRow(defenseID: UUID, in state: SubjectState) -> [CellContent]? {
        guard let defense = state.defenses.first(where: { $0.id == defenseID }),
              let record = record(of: defense, in: state),
              let student = state.students.first(where: { $0.id == defense.studentID }),
              let work = state.works.first(where: { $0.id == defense.workID }) else { return nil }
        let questions = defense.askedQuestions.map { "\($0.text) — \(DefenseRules.resultText($0.result))" }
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

    // MARK: Helpers

    /// In the order recorded: by `recordedAt`, ties by position.
    private func orderedByRecording(_ defenses: [Defense]) -> [Defense] {
        defenses.enumerated().sorted { ($0.element.recordedAt, $0.offset) < ($1.element.recordedAt, $1.offset) }.map(\.element)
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
