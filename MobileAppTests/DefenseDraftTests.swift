import Foundation
import Testing
@testable import MobileApp

@MainActor
struct DefenseDraftTests {
    private func label(_ draft: DefenseDraft) -> String {
        String(localized: draft.saveLabel)
    }

    @Test func emptyDraftNeedsAQuestionOrAGrade() {
        let draft = DefenseDraft(studentID: UUID())
        #expect(draft.problems == [.noQuestionOrGrade])
        #expect(label(draft) == "Add a question or a grade")
    }

    @Test func gradeAloneCanBeSaved() {
        let draft = DefenseDraft(studentID: UUID(), grade: 8)
        #expect(draft.problems.isEmpty)
        #expect(draft.inputs(knownPreparedIDs: []) == [])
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

    private func record(_ texts: [String], workID: UUID = UUID()) -> DefenseRecord {
        DefenseRecord(
            id: UUID(), studentID: UUID(), studentName: "Petrov Ivan", isStudentListed: true, workID: workID, date: "2026-09-15",
            attempt: 1, recordedAt: Date(), value: "1/2",
            askedQuestions: texts.map { AskedQuestion(text: $0, result: .answered) }, grade: nil, note: ""
        )
    }

    @Test func editingMatchesPreparedQuestionsExactly() {
        let workID = UUID()
        let sessionID = UUID()
        let goneID = UUID()
        let bank = [
            PreparedQuestion(id: sessionID, workID: workID, text: "what is a session?"),
            PreparedQuestion(id: goneID, workID: workID, text: "Gone?"),
        ]
        let draft = DefenseDraft(editing: record(["What is a session?", " Gone? "], workID: workID), preparedQuestions: bank)
        #expect(draft.questions.map(\.source) == [.asked("What is a session?"), .prepared(goneID)])
    }

    @Test func editingMatchesOnePreparedQuestionOnce() {
        let workID = UUID()
        let id = UUID()
        let bank = [PreparedQuestion(id: id, workID: workID, text: "Why?")]
        let draft = DefenseDraft(editing: record(["Why?", "Why?"], workID: workID), preparedQuestions: bank)
        #expect(draft.questions.map(\.source) == [.prepared(id), .asked("Why?")])
    }
}
