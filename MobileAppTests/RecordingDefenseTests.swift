import Foundation
import Testing
@testable import MobileApp

@MainActor
private struct Fixture {
    let world: TestWorld
    let subject: Subject
    let spreadsheet: SpreadsheetID
    let student: Student
    let lab1: Work
    let lab2: Work
    let closure: PreparedQuestion
    var session: TeacherSession { world.session }
    var journal: [[String]] { world.sheets.rows(world.sheet(.journal), in: spreadsheet) }
}

@MainActor
struct RecordingDefenseTests {
    private func fixture() async throws -> Fixture {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1", "21-1/1"]],
            works: [["", "Lab 1", "Lab"], ["", "Lab 2", "Lab"]]
        )
        let session = world.session
        let student = try #require(session.students(subjectID: subject.id).first)
        let lab1 = try #require(session.works(subjectID: subject.id).first { $0.name == "Lab 1" })
        let lab2 = try #require(session.works(subjectID: subject.id).first { $0.name == "Lab 2" })
        let closure = try await session.addPreparedQuestion(subjectID: subject.id, workID: lab1.id, text: "What is a closure?")
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        return Fixture(world: world, subject: subject, spreadsheet: spreadsheet, student: student, lab1: lab1, lab2: lab2, closure: closure)
    }

    @Test func recordingNeedsNoPair() async throws {
        let f = try await fixture()
        f.session.endPair()
        _ = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab2.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        await f.session.waitForPushes()
        let row = try #require(f.journal.dropFirst().first)
        #expect(row[6] == "Lab 2")
        #expect(row[7] == "1")
    }

    @Test func recordingOnAnotherSubjectsWorkIsRefused() async throws {
        let f = try await fixture()
        let (other, _) = try await f.world.connectedSubject("Databases", students: [], works: [["", "Lab 9", "Lab"]])
        let otherWork = try #require(f.session.works(subjectID: other.id).first)
        await f.session.waitForPushes()
        let before = (f.session.pendingChangeCount(subjectID: f.subject.id), f.session.pendingChangeCount(subjectID: other.id))
        await #expect(throws: TeacherSessionError.unknownWork) {
            try await f.session.recordDefense(subjectID: f.subject.id, workID: otherWork.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        }
        #expect(f.session.pendingChangeCount(subjectID: f.subject.id) == before.0)
        #expect(f.session.pendingChangeCount(subjectID: other.id) == before.1)
    }

    @Test func recordingForAnUnknownSubjectIsRefused() async throws {
        let f = try await fixture()
        await #expect(throws: TeacherSessionError.unknownSubject) {
            try await f.session.recordDefense(subjectID: UUID(), workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        }
    }

    @Test func newJournalRowLeavesTeachersRowsAlone() async throws {
        let f = try await fixture()
        f.world.sheets.teacherAppendRow(["", "", "", "Checked on paper"], sheet: f.world.sheet(.journal), in: f.spreadsheet)

        let defense = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        await f.session.waitForPushes()

        #expect(f.journal.dropFirst().map(\.first) == [defense.id.uuidString, ""])
        #expect(f.journal.last == ["", "", "", "Checked on paper"])
    }

    @Test func newRowAfterDeleteInSameRunStaysAboveTeachersBlankIDRow() async throws {
        let f = try await fixture()
        let first = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        let second = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 6, note: "")
        await f.session.waitForPushes()
        // The teacher's row sits between the app's two rows and has no ID.
        f.world.sheets.teacherInsertRow(at: 2, sheet: f.world.sheet(.journal), in: f.spreadsheet)
        f.world.sheets.teacherSetRow(["", "", "", "Checked on paper"], at: 2, sheet: f.world.sheet(.journal), in: f.spreadsheet)

        f.world.sheets.isOffline = true
        try await f.session.deleteDefense(id: second.id)
        let third = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 7, note: "")
        await f.session.waitForPushes()
        f.world.sheets.isOffline = false
        try await f.session.push(subjectID: f.subject.id)

        #expect(f.journal.dropFirst().map(\.first) == [first.id.uuidString, third.id.uuidString, ""])
        #expect(f.journal.last == ["", "", "", "Checked on paper"])
        #expect(!f.session.hasPendingChanges(subjectID: f.subject.id))
    }

    @Test func journalRowHasEveryColumn() async throws {
        let f = try await fixture()
        let defense = try await f.session.recordDefense(
            subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id,
            questions: [
                AskedQuestionInput(source: .prepared(f.closure.id), result: .answered),
                AskedQuestionInput(source: .typed("Explain ARC"), result: .half),
            ],
            grade: nil,
            note: "Good start\n\n  Needs practice "
        )
        await f.session.waitForPushes()

        #expect(f.journal.dropFirst().count == 1)
        #expect(f.journal[1] == [
            defense.id.uuidString, "2026-09-15", f.student.id.uuidString, "Shevchenko Taras", "21-1", "21-1/1", "Lab 1",
            "1", "", "1.5/2", "What is a closure? — answered\nExplain ARC — half", "• Good start\n• Needs practice",
        ])
        #expect(f.world.sheets.cell(f.world.sheet(.journal), "H2", in: f.spreadsheet).content == .number(1))
        #expect(f.world.sheets.cell(f.world.sheet(.journal), "J2", in: f.spreadsheet).content == .text("1.5/2"))
    }

    @Test func gradeAndScoresInJournal() async throws {
        let f = try await fixture()
        _ = try await f.session.recordDefense(
            subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id,
            questions: [
                AskedQuestionInput(source: .prepared(f.closure.id), result: .answered),
                AskedQuestionInput(source: .typed("Explain ARC"), result: .score(6)),
            ],
            grade: 7,
            note: ""
        )
        await f.session.waitForPushes()
        #expect(f.journal[1][8] == "7")
        #expect(f.journal[1][9] == "8")
    }

    @Test func notAnsweredCountsAsOneInMixedAverage() async throws {
        let f = try await fixture()
        _ = try await f.session.recordDefense(
            subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id,
            questions: [
                AskedQuestionInput(source: .typed("Explain ARC"), result: .notAnswered),
                AskedQuestionInput(source: .typed("Explain GCD"), result: .score(6)),
            ],
            grade: nil,
            note: ""
        )
        await f.session.waitForPushes()
        #expect(f.journal[1][9] == "4")
    }

    @Test func noQuestionsNoGradeSaves() async throws {
        let f = try await fixture()
        _ = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: nil, note: "")
        await f.session.waitForPushes()
        #expect(f.journal[1][9] == "0/0")
        // The spreadsheet trims trailing empty cells, so Questions and Comments are not in the row at all.
        #expect(f.journal[1].count == 10)
    }

    @Test func typedQuestionJoinsPreparedOnce() async throws {
        let f = try await fixture()
        _ = try await f.session.recordDefense(
            subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [AskedQuestionInput(source: .typed("Explain ARC"), result: .answered)], grade: nil, note: "")
        await f.session.waitForPushes()
        #expect(f.session.preparedQuestions(subjectID: f.subject.id, workID: f.lab1.id).map(\.text) == ["What is a closure?", "Explain ARC"])
        #expect(f.world.sheets.rows(f.world.sheet(.questions), in: f.spreadsheet).contains { $0.last == "Explain ARC" })

        _ = try await f.session.recordDefense(
            subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [AskedQuestionInput(source: .typed("  what is a CLOSURE? "), result: .answered)], grade: nil, note: "")
        #expect(f.session.preparedQuestions(subjectID: f.subject.id, workID: f.lab1.id).count == 2)
    }

    @Test func attemptsAcrossRetakes() async throws {
        let f = try await fixture()
        let first = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 4, note: "")
        f.world.setToday("2026-09-22")
        let second = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 8, note: "")
        #expect(first.attempt == 1 && second.attempt == 2)

        let previous = f.session.previousDefenses(subjectID: f.subject.id, studentID: f.student.id, workID: f.lab1.id)
        #expect(previous.map(\.attempt) == [1, 2])
        #expect(previous.map(\.date) == ["2026-09-15", "2026-09-22"])

        let other = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab2.id, studentID: f.student.id, questions: [], grade: 9, note: "")
        await f.session.waitForPushes()
        #expect(other.attempt == 1)
        #expect(f.journal.dropFirst().map { $0[7] } == ["1", "2", "1"])
    }

    @Test func validationErrors() async throws {
        let f = try await fixture()
        let session = f.session
        let student = f.student.id
        await #expect(throws: TeacherSessionError.invalidGrade) { try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: student, questions: [], grade: 0, note: "") }
        await #expect(throws: TeacherSessionError.invalidGrade) { try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: student, questions: [], grade: 11, note: "") }
        for score in [0, 11] {
            await #expect(throws: TeacherSessionError.invalidScore) {
                try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: student, questions: [AskedQuestionInput(source: .typed("Q"), result: .score(score))], grade: nil, note: "")
            }
        }
        await #expect(throws: TeacherSessionError.emptyQuestion) {
            try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: student, questions: [AskedQuestionInput(source: .typed("   "), result: .answered)], grade: nil, note: "")
        }
        await #expect(throws: TeacherSessionError.unknownStudent) {
            try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: UUID(), questions: [], grade: nil, note: "")
        }
        await #expect(throws: TeacherSessionError.unknownQuestion) {
            try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: student, questions: [AskedQuestionInput(source: .prepared(UUID()), result: .answered)], grade: nil, note: "")
        }
        #expect(f.journal.dropFirst().isEmpty)
    }

    @Test func pairListsOnlyThisPair() async throws {
        let f = try await fixture()
        let session = f.session
        _ = try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        f.world.now = f.world.now.addingTimeInterval(60)
        try session.startPair(subjectID: f.subject.id, group: "21-1", subgroup: nil, workID: f.lab1.id)
        let b = try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 6, note: "")
        #expect(session.pairDefenses().map(\.id) == [b.id])
        let c = try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 7, note: "")
        #expect(session.pairDefenses().map(\.id) == [c.id, b.id])
    }

    @Test func recordShowsItsSummaryValue() async throws {
        let f = try await fixture()
        let graded = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 8, note: "")
        #expect(graded.value == "8")
        #expect(graded.recordedAt == f.world.now)
        let questions = [
            AskedQuestionInput(source: .prepared(f.closure.id), result: .answered),
            AskedQuestionInput(source: .typed("What is hoisting?"), result: .half),
        ]
        let answered = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: questions, grade: nil, note: "")
        #expect(answered.value == "1.5/2")
        let scored = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [AskedQuestionInput(source: .typed("Explain ARC"), result: .score(7))], grade: nil, note: "")
        #expect(scored.value == "7")
    }

    // MARK: The pair's Work removed in the spreadsheet

    @Test func removedWorkEndsPairAndRefusesDefenses() async throws {
        let f = try await fixture()
        let session = f.session
        let defense = try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        await session.waitForPushes()
        // Works sheet: header, Lab 1, Lab 2.
        f.world.sheets.teacherDeleteRow(at: 1, sheet: f.world.sheet(.works), in: f.spreadsheet)

        try await session.syncNow()

        #expect(session.pair == nil)
        await #expect(throws: TeacherSessionError.unknownWork) {
            try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 6, note: "")
        }
        await #expect(throws: TeacherSessionError.unknownWork) {
            try await session.updateDefense(id: defense.id, questions: [AskedQuestionInput(source: .typed("Explain ARC"), result: .answered)], grade: 6, note: "")
        }
        await #expect(throws: TeacherSessionError.unknownWork) {
            try await session.deleteDefense(id: defense.id)
        }
        #expect(!session.hasPendingChanges(subjectID: f.subject.id))
        #expect(!f.world.sheets.rows(f.world.sheet(.questions), in: f.spreadsheet).contains { $0.contains("Explain ARC") })
        #expect(f.journal.dropFirst().map { [$0[0], $0[6], $0[8]] } == [[defense.id.uuidString, "Lab 1", "5"]])
    }

    @Test func defenseRecordedBeforeWorkRemovedReachesJournal() async throws {
        let f = try await fixture()
        f.world.sheets.isOffline = true
        let defense = try await f.session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [], grade: 5, note: "")
        await f.session.waitForPushes()
        // Works sheet: header, Lab 1, Lab 2.
        f.world.sheets.teacherDeleteRow(at: 1, sheet: f.world.sheet(.works), in: f.spreadsheet)

        f.world.sheets.isOffline = false
        try await f.session.syncNow()

        #expect(f.journal.dropFirst().map { [$0[0], $0[6], $0[8]] } == [[defense.id.uuidString, "Lab 1", "5"]])
        #expect(!f.session.hasPendingChanges(subjectID: f.subject.id))
        #expect(f.session.pair == nil)
        #expect(f.session.works(subjectID: f.subject.id).map(\.name) == ["Lab 2"])
    }

    // MARK: Editing keeps the bank as it is

    @Test func askedQuestionKeptOnEditDoesNotRejoinTheBank() async throws {
        let f = try await fixture()
        let session = f.session
        let defense = try await session.recordDefense(subjectID: f.subject.id, workID: f.lab1.id, studentID: f.student.id, questions: [AskedQuestionInput(source: .typed("Why?"), result: .answered)], grade: nil, note: "")
        let why = try #require(session.preparedQuestions(subjectID: f.subject.id, workID: f.lab1.id).first { $0.text == "Why?" })
        try await session.removePreparedQuestion(subjectID: f.subject.id, questionID: why.id)

        _ = try await session.updateDefense(id: defense.id, questions: [AskedQuestionInput(source: .asked("Why?"), result: .half)], grade: nil, note: "")
        await session.waitForPushes()

        #expect(!session.preparedQuestions(subjectID: f.subject.id, workID: f.lab1.id).contains { $0.text == "Why?" })
        #expect(f.journal.dropFirst().first?[10].contains("Why?") == true)
    }

    // MARK: A Student a pull removed

    @Test func defenseOfARemovedStudentStaysInThePairAndCanBeDeleted() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Petrov Ivan", "21-1", "21-1/1"], ["", "Shevchenko Taras", "21-1", "21-1/1"]],
            works: [["", "Lab 1", "Lab"]]
        )
        let session = world.session
        let petrov = try #require(session.students(subjectID: subject.id).first { $0.fullName == "Petrov Ivan" })
        let lab = try #require(session.works(subjectID: subject.id).first)
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab.id)
        world.sheets.isOffline = true
        let defense = try await session.recordDefense(subjectID: subject.id, workID: lab.id, studentID: petrov.id, questions: [], grade: 5, note: "")
        await session.waitForPushes()
        // Students sheet: header, Petrov, Shevchenko.
        world.sheets.teacherDeleteRow(at: 1, sheet: world.sheet(.students), in: spreadsheet)

        world.sheets.isOffline = false
        try await session.syncNow()

        let kept = try #require(session.pairDefenses().first { $0.id == defense.id })
        #expect(!kept.isStudentListed)
        #expect(kept.studentName == "Petrov Ivan")

        try await session.deleteDefense(id: defense.id)
        try await session.syncNow()

        #expect(session.pendingChangeCount(subjectID: subject.id) == 0)
        #expect(session.pairDefenses().isEmpty)
        #expect(!world.sheets.rows(world.sheet(.journal), in: spreadsheet).contains { $0.first == defense.id.uuidString })
    }
}
