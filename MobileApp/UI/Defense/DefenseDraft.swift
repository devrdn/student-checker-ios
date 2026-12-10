import Foundation

/// An Asked Question while the Defense is being edited. It starts unmarked (`result == nil`), so a forgotten mark
/// never reaches the Journal or a Group sheet: the core's `AnswerResult` has no unmarked case.
struct DraftQuestion: Identifiable, Equatable {
    let id: UUID
    var source: QuestionSource
    var text: String
    var result: AnswerResult?

    init(id: UUID = UUID(), source: QuestionSource, text: String, result: AnswerResult? = nil) {
        self.id = id
        self.source = source
        self.text = text
        self.result = result
    }
}

/// What still keeps a draft from being saved, in the order the teacher fixes it.
enum DraftProblem: Equatable {
    /// No question and no Grade: a Defense needs at least one of them.
    case noQuestionOrGrade
    case unmarked(count: Int)
}

/// The Defense editor's state: a Defense that may not be complete yet.
struct DefenseDraft: Equatable {
    var studentID: UUID
    var questions: [DraftQuestion]
    var grade: Int?
    var note: String

    init(studentID: UUID, questions: [DraftQuestion] = [], grade: Int? = nil, note: String = "") {
        self.studentID = studentID
        self.questions = questions
        self.grade = grade
        self.note = note
    }

    /// A saved Defense with the results it was saved with. A question whose text, trimmed, equals a Prepared
    /// Question's text exactly (case included) is that Prepared Question, once: a second record of the same text is
    /// kept as asked. The rest are kept as asked, so saving never adds them to the bank.
    init(editing record: DefenseRecord, preparedQuestions: [PreparedQuestion]) {
        var unused = preparedQuestions
        self.init(
            studentID: record.studentID,
            questions: record.askedQuestions.map { asked in
                let text = asked.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let index = unused.firstIndex { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == text }
                let match = index.map { unused.remove(at: $0) }
                return DraftQuestion(source: match.map { .prepared($0.id) } ?? .asked(asked.text), text: asked.text, result: asked.result)
            },
            grade: record.grade,
            note: record.note
        )
    }

    /// Empty when the draft can be saved: a question or a Grade, every question marked. A Note is optional.
    var problems: [DraftProblem] {
        var problems: [DraftProblem] = []
        if questions.isEmpty, grade == nil { problems.append(.noQuestionOrGrade) }
        let unmarked = questions.count { $0.result == nil }
        if unmarked > 0 { problems.append(.unmarked(count: unmarked)) }
        return problems
    }

    /// "Save", or what to do first before the draft can be saved.
    var saveLabel: LocalizedStringResource {
        switch problems.first {
        case nil: "Save"
        case .noQuestionOrGrade: "Add a question or a grade"
        case .unmarked(count: 1): "Mark 1 question"
        case .unmarked(let count): "Mark \(count) questions"
        }
    }

    /// The questions to save, in order; nil while the draft has a problem. `knownPreparedIDs` are the Work's Prepared
    /// Questions as they are now: one a sync removed while the draft was open is saved by its text as an asked
    /// question, which never rejoins the bank.
    func inputs(knownPreparedIDs: Set<UUID>) -> [AskedQuestionInput]? {
        guard problems.isEmpty else { return nil }
        return questions.compactMap { question in
            question.result.map { AskedQuestionInput(source: Self.savedSource(of: question, knownPreparedIDs: knownPreparedIDs), result: $0) }
        }
    }

    private static func savedSource(of question: DraftQuestion, knownPreparedIDs: Set<UUID>) -> QuestionSource {
        if case .prepared(let id) = question.source, !knownPreparedIDs.contains(id) {
            return .asked(question.text)
        }
        return question.source
    }
}
