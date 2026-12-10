import Foundation
import Testing
@testable import MobileApp

@MainActor
struct ScreenHelperTests {
    @Test func spreadsheetIDFromALink() {
        #expect(ConnectExistingSheet.spreadsheetID(from: "https://docs.google.com/spreadsheets/d/abc123/edit#gid=0")?.rawValue == "abc123")
    }

    @Test func signInConfirmationOnlyForANewSignIn() {
        #expect(AccountMenu.signedInEmail(before: .signedOut, after: .signedIn(email: "a@b.c")) == "a@b.c")
        #expect(AccountMenu.signedInEmail(before: .signedOut, after: .signedOut) == nil)
        #expect(AccountMenu.signedInEmail(before: .signedIn(email: "a@b.c"), after: .signedIn(email: "a@b.c")) == nil)
        #expect(AccountMenu.signedInEmail(before: .notConfigured, after: .notConfigured) == nil)
    }

    @Test func spreadsheetIDFromABareID() {
        #expect(ConnectExistingSheet.spreadsheetID(from: "  abc123 ")?.rawValue == "abc123")
    }

    @Test func spreadsheetIDFromBlankTextIsNil() {
        #expect(ConnectExistingSheet.spreadsheetID(from: "  \n ") == nil)
        #expect(ConnectExistingSheet.spreadsheetID(from: "") == nil)
    }

    @Test func studentsAreGroupedByGroupThenSubgroup() {
        func student(_ name: String, _ group: String, _ subgroup: String?) -> Student {
            Student(id: UUID(), fullName: name, group: group, subgroup: subgroup)
        }
        let a = student("A", "21-1", "21-1/2")
        let b = student("B", "21-1", "21-1/1")
        let c = student("C", "21-1", nil)
        let d = student("D", "", nil)
        let e = student("E", "21-2", "21-2/1")

        let sections = StudentsView.sections(of: [a, b, c, d, e], groupOrder: ["", "21-1", "21-2"])

        #expect(sections.map(\.group) == ["21-1", "21-2", ""])
        #expect(sections.map { $0.students.map(\.fullName) } == [["B", "A", "C"], ["E"], ["D"]])
    }

    // MARK: The roster's Group

    @Test func groupChoiceLabels() {
        #expect(GroupChoice(group: "21-1", subgroup: nil).label == "21-1")
        #expect(GroupChoice(group: "21-1", subgroup: "21-1/1").label == "21-1/1")
        #expect(GroupChoice(group: "ИП-21", subgroup: "1").label == "ИП-21 / 1")
        #expect(GroupChoice(group: "", subgroup: nil).label == "No Group")
    }

    private func scratchDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: UUID().uuidString))
    }

    @Test func rememberedGroupIsChosenAgain() throws {
        let defaults = try scratchDefaults()
        let subjectID = UUID()
        let first = GroupChoice(group: "21-1", subgroup: nil)
        let second = GroupChoice(group: "21-1", subgroup: "21-1/2")
        let other = GroupChoice(group: "21-2", subgroup: nil)

        RosterGroupMemory(defaults: defaults).remember(second, subjectID: subjectID)

        #expect(RosterGroupMemory(defaults: defaults).choice(subjectID: subjectID, among: [first, second, other]) == second)
        // Each Subject remembers its own; one with nothing remembered opens on the first.
        #expect(RosterGroupMemory(defaults: defaults).choice(subjectID: UUID(), among: [first, second, other]) == first)
    }

    @Test func rememberedGroupGoneFallsBackToTheFirst() throws {
        let memory = RosterGroupMemory(defaults: try scratchDefaults())
        let subjectID = UUID()
        memory.remember(GroupChoice(group: "21-3", subgroup: nil), subjectID: subjectID)

        let choices = [GroupChoice(group: "21-1", subgroup: nil), GroupChoice(group: "21-2", subgroup: nil)]
        #expect(memory.choice(subjectID: subjectID, among: choices) == choices[0])
        #expect(memory.choice(subjectID: subjectID, among: []) == nil)
    }

    // MARK: Sync status

    private func line(_ error: (any Error)?, _ pending: Int, syncsAutomatically: Bool = true) -> String? {
        SyncStatus.line(error: error, pending: pending, syncsAutomatically: syncsAutomatically).map { String(localized: $0) }
    }

    @Test func quietLineForOffline() {
        #expect(line(GatewayError.offline, 5) == "Offline · 5 changes saved on iPhone")
        #expect(line(GatewayError.offline, 1) == "Offline · 1 change saved on iPhone")
        #expect(line(GatewayError.offline, 0) == "Offline")
        #expect(line(GatewayError.rateLimited, 2) == "Waiting for Google Sheets · 2 changes saved on iPhone")
        #expect(line(nil, 2, syncsAutomatically: false) == "Sync is off · 2 changes saved on iPhone")
        #expect(line(nil, 3) == "3 changes waiting to sync")
        // A problem the teacher must fix has the banner instead.
        #expect(line(GatewayError.notSignedIn, 4) == nil)
    }

    /// The line is there with nothing waiting too, so the rows never move when a change comes and goes.
    @Test func quietLineWhenNothingWaits() {
        #expect(line(nil, 0) == "All changes synced")
        #expect(line(nil, 0, syncsAutomatically: false) == "Sync is off")
    }

    @Test func bannerOnlyForProblemsTheTeacherMustFix() {
        for error in [GatewayError.offline, .rateLimited, .temporarilyUnavailable] {
            #expect(!SyncStatus.showsBanner(for: error), "\(error)")
        }
        for error in [GatewayError.notSignedIn, .sheetNotFound("Journal"), .permissionDenied] {
            #expect(SyncStatus.showsBanner(for: error), "\(error)")
        }
    }

    // MARK: Work chips

    @Test func chipReadsItsMeaning() {
        let lab1 = Work(id: UUID(), name: "Lab 1", kind: .lab)
        let lab2 = Work(id: UUID(), name: "Lab 2", kind: .lab)

        #expect(WorkChip.accessibilityText(for: WorkMark(work: lab2, value: "1.5/2", isGrade: false, attempts: 2))
            == "Lab 2, 1.5 of 2 answered, attempt 2")
        #expect(WorkChip.accessibilityText(for: WorkMark(work: lab1, value: "8", isGrade: true, attempts: 1))
            == "Lab 1, grade 8, attempt 1")
        #expect(WorkChip.accessibilityText(for: WorkMark(work: lab1, value: "7", isGrade: false, attempts: 1))
            == "Lab 1, score 7, attempt 1")
        #expect(WorkChip.accessibilityText(for: WorkMark(work: lab2, value: nil, isGrade: false, attempts: 0))
            == "Lab 2, not defended")
    }

    // MARK: The Student screen

    private func record(attempt: Int, value: String, grade: Int?) -> DefenseRecord {
        DefenseRecord(id: UUID(), studentID: UUID(), studentName: "Petrov Ivan", isStudentListed: true, workID: UUID(),
                      date: "2026-09-15", attempt: attempt, recordedAt: Date(), value: value, askedQuestions: [], grade: grade, note: "")
    }

    @Test func attemptReadsItsMeaning() {
        #expect(AttemptRow.accessibilityText(for: record(attempt: 2, value: "1.5/2", grade: nil)) == "Attempt 2, 2026-09-15, 1.5 of 2 answered")
        #expect(AttemptRow.accessibilityText(for: record(attempt: 1, value: "8", grade: 8)) == "Attempt 1, 2026-09-15, grade 8")
    }

    @Test func removalSaysWhyItIsDisabled() {
        #expect(StudentView.removalBlock(isConnected: false, hasPendingChanges: false) == LocalizedStringResource("Connect a spreadsheet first"))
        #expect(StudentView.removalBlock(isConnected: true, hasPendingChanges: true) == LocalizedStringResource("Sync this Student's Defenses first"))
        #expect(StudentView.removalBlock(isConnected: true, hasPendingChanges: true, hasDefenses: false) == LocalizedStringResource("Sync this Student first"))
        #expect(StudentView.removalBlock(isConnected: true, hasPendingChanges: false) == nil)
    }

    @Test func removedStudentsScreenSkipsWorksWithoutDefenses() {
        let lab = Work(id: UUID(), name: "Lab 1", kind: .lab)
        let empty = WorkDefenses(workID: lab.id, work: lab, defenses: [])
        let done = WorkDefenses(workID: UUID(), work: nil, defenses: [record(attempt: 1, value: "8", grade: 8)])
        #expect(StudentView.visibleSections([empty, done], isStudentListed: false) == [done])
        #expect(StudentView.visibleSections([empty, done], isStudentListed: true) == [empty, done])
        #expect(StudentView.visibleSections([empty], isStudentListed: false).isEmpty)
    }

    // MARK: Chips share one width

    @Test func chipsTakeTheWidestNameWithinLimits() {
        // Narrow names: the minimum, so short Lab names still make a 44 pt target and line up.
        #expect(WorkChip.sharedWidth(widestContent: 20, padding: 8, minimum: 56, maximum: 120) == 56)
        // The widest name and its padding.
        #expect(WorkChip.sharedWidth(widestContent: 70.2, padding: 8, minimum: 56, maximum: 120) == 87)
        // A very long name does not widen every chip past the limit; it wraps or scales inside it.
        #expect(WorkChip.sharedWidth(widestContent: 300, padding: 8, minimum: 56, maximum: 120) == 120)
    }

    // MARK: The editor says which attempt it is

    @Test func editorSaysNewAttemptOrWhichOneItEdits() {
        #expect(EditorHeader.modeLine(isNew: true, attempt: 3, date: "10 Dec 2026") == "New Defense · Attempt 3")
        #expect(EditorHeader.modeLine(isNew: false, attempt: 1, date: "10 Dec 2026") == "Editing Attempt 1 · 10 Dec 2026")
    }

    // MARK: Confirmations name what goes

    @Test func deletingAnAttemptNamesItAndTheWork() {
        #expect(AttemptRow.deleteTitle(attempt: 3, workName: "Lab 1") == "Delete Attempt 3 of Lab 1?")
    }

    @Test func removingAPreparedQuestionNamesIt() {
        #expect(PreparedQuestionsView.removalTitle(question: "What is a cookie?", workName: "Lab 1")
            == "Remove “What is a cookie?” from Lab 1?")
        // A long question is cut at a word, so the title stays one or two lines.
        let long = "How does routing work in a PHP framework and what is a front controller?"
        #expect(PreparedQuestionsView.removalTitle(question: long, workName: "Lab 2")
            == "Remove “How does routing work in a PHP…” from Lab 2?")
    }

    @Test func skippedRowTexts() {
        #expect(PreparedQuestionsView.skippedRowText(.init(rowNumber: 3, reason: .noText)) == "Row 3: the Text column is empty.")
        #expect(PreparedQuestionsView.skippedRowText(.init(rowNumber: 4, reason: .noWork)) == "Row 4: no Work is given.")
        #expect(PreparedQuestionsView.skippedRowText(.init(rowNumber: 5, reason: .unknownWork("L1"))) == "Row 5: no Work is named “L1”.")
        #expect(PreparedQuestionsView.skippedRowText(.init(rowNumber: 6, reason: .removedWork))
            == "Row 6: its Work is no longer in the Works sheet.")
    }

    @Test func skippedRowsFooterNamesTheQuestionsSheet() {
        // A connection made since version 3 has its Questions sheet hidden; an older one, visible.
        let joined = SpreadsheetConnection(spreadsheetID: SpreadsheetID(rawValue: "S"), sheetPrefix: "Programming", titleStyle: .joined)
        let spaced = SpreadsheetConnection(spreadsheetID: SpreadsheetID(rawValue: "S"), sheetPrefix: nil, titleStyle: .spaced)
        #expect(PreparedQuestionsView.skippedRowsFooter(joined)
            == "Fix these rows in the hidden sheet “Programming-Questions” (View › Hidden sheets in Google Sheets), then load again.")
        #expect(PreparedQuestionsView.skippedRowsFooter(spaced) == "Fix these rows in the sheet “Questions”, then load again.")
    }
}
