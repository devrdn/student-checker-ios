import Foundation
import Testing
@testable import MobileApp

@MainActor
struct DefenseDraftTests {
    private func label(_ draft: DefenseDraft) -> String {
        String(localized: draft.saveLabel)
    }

    @Test func emptyDraftNeedsAStudentFirst() {
        let draft = DefenseDraft()
        #expect(draft.problems == [.noStudent, .noQuestions])
        #expect(draft.inputs(knownPreparedIDs: []) == nil)
        #expect(label(draft) == "Choose a Student")
    }

    @Test func studentWithoutQuestionsNeedsAQuestion() {
        let draft = DefenseDraft(studentID: UUID())
        #expect(draft.problems == [.noQuestions])
        #expect(label(draft) == "Add a question")
    }

    @Test func unmarkedQuestionBlocksSaving() {
        let draft = DefenseDraft(studentID: UUID(), questions: [
            DraftQuestion(source: .typed("A"), text: "A", result: .answered),
            DraftQuestion(source: .typed("B"), text: "B", result: nil),
        ])
        #expect(draft.problems == [.unmarked(count: 1)])
        #expect(label(draft) == "Mark 1 question")
        #expect(draft.inputs(knownPreparedIDs: []) == nil)
    }

    @Test func severalUnmarkedQuestionsAreCounted() {
        let draft = DefenseDraft(studentID: UUID(), questions: [
            DraftQuestion(source: .typed("A"), text: "A"),
            DraftQuestion(source: .typed("B"), text: "B"),
        ])
        #expect(draft.problems == [.unmarked(count: 2)])
        #expect(label(draft) == "Mark 2 questions")
    }

    @Test func markedDraftGivesInputsInOrder() {
        let preparedID = UUID()
        let draft = DefenseDraft(studentID: UUID(), questions: [
            DraftQuestion(source: .prepared(preparedID), text: "What does a PHP session store?", result: .half),
            DraftQuestion(source: .typed("Why?"), text: "Why?", result: .score(7)),
        ])
        #expect(draft.problems.isEmpty)
        #expect(label(draft) == "Save")
        #expect(draft.inputs(knownPreparedIDs: [preparedID]) == [
            AskedQuestionInput(source: .prepared(preparedID), result: .half),
            AskedQuestionInput(source: .typed("Why?"), result: .score(7)),
        ])
    }

    @Test func preparedQuestionGoneFromTheWorkIsSavedAsAsked() {
        let keptID = UUID()
        let removedID = UUID()
        let draft = DefenseDraft(studentID: UUID(), questions: [
            DraftQuestion(source: .prepared(keptID), text: "What does a PHP session store?", result: .answered),
            DraftQuestion(source: .prepared(removedID), text: "What is a cookie?", result: .half),
        ])
        #expect(draft.inputs(knownPreparedIDs: [keptID]) == [
            AskedQuestionInput(source: .prepared(keptID), result: .answered),
            AskedQuestionInput(source: .asked("What is a cookie?"), result: .half),
        ])
    }

    @Test func gradeAndNoteAreOptional() {
        let draft = DefenseDraft(studentID: UUID(), questions: [
            DraftQuestion(source: .typed("A"), text: "A", result: .notAnswered),
        ], grade: nil, note: "")
        #expect(draft.problems.isEmpty)
        #expect(draft.inputs(knownPreparedIDs: []) == [AskedQuestionInput(source: .typed("A"), result: .notAnswered)])
    }

    @Test func editingKeepsResults() {
        let studentID = UUID()
        let record = DefenseRecord(
            id: UUID(), studentID: studentID, studentName: "Petrov Ivan", isStudentListed: true, workID: UUID(), date: "2026-09-15",
            attempt: 1, recordedAt: Date(), value: "1/2",
            askedQuestions: [AskedQuestion(text: "A", result: .answered), AskedQuestion(text: "B", result: .notAnswered)],
            grade: 6, note: "Good"
        )
        let draft = DefenseDraft(editing: record, preparedQuestions: [])
        #expect(draft.problems.isEmpty)
        #expect(draft.studentID == studentID)
        #expect(draft.grade == 6)
        #expect(draft.note == "Good")
        #expect(draft.inputs(knownPreparedIDs: []) == [
            AskedQuestionInput(source: .asked("A"), result: .answered),
            AskedQuestionInput(source: .asked("B"), result: .notAnswered),
        ])
    }

    @Test func editingMatchesPreparedQuestionsByText() {
        let sessionID = UUID()
        let workID = UUID()
        let record = DefenseRecord(
            id: UUID(), studentID: UUID(), studentName: "Petrov Ivan", isStudentListed: true, workID: workID, date: "2026-09-15",
            attempt: 1, recordedAt: Date(), value: "1/2",
            askedQuestions: [AskedQuestion(text: "What is a session?", result: .answered), AskedQuestion(text: "Gone", result: .half)],
            grade: nil, note: ""
        )
        let bank = [PreparedQuestion(id: sessionID, workID: workID, text: " what is a SESSION? ")]
        let draft = DefenseDraft(editing: record, preparedQuestions: bank)
        #expect(draft.questions.map(\.source) == [.prepared(sessionID), .asked("Gone")])
    }
}
