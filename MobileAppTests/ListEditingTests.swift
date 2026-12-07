import Foundation
import Testing
@testable import MobileApp

@MainActor
struct ListEditingTests {
    @Test func addStudentWritesRow() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()

        let student = try await world.session.addStudent(subjectID: subject.id, fullName: " Bondar  Oksana", group: "21-1", subgroup: "21-1/2")

        #expect(student.fullName == "Bondar Oksana")
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).last == [student.id.uuidString, "Bondar Oksana", "21-1", "21-1/2"])
        #expect(world.sheets.cell(world.sheet(.students), "C2", in: spreadsheet).content == .text("21-1"))
        #expect(world.session.students(subjectID: subject.id).contains(student))
    }

    @Test func listEditsNeedConnection() async throws {
        let world = try TestWorld()
        let subject = try world.session.createSubject(name: "Web development")

        await #expect(throws: TeacherSessionError.notConnected) {
            try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        }
    }

    @Test func importSkipsBlankAndDuplicateLines() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Bondar Oksana", "21-2"]])

        let added = try await world.session.importStudents(
            subjectID: subject.id,
            fullNames: "Bondar Oksana\n\n  Melnyk   Petro \nmelnyk petro\nShevchenko Taras",
            group: "21-2",
            subgroup: nil
        )

        #expect(added.map(\.fullName) == ["Melnyk Petro", "Shevchenko Taras"])
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).dropFirst().count == 3)
    }

    @Test func addWorkAndRefuseSecondIndividual() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()

        let lab2 = try await world.session.addWork(subjectID: subject.id, name: "Lab 2", kind: .lab)
        #expect(world.sheets.rows(world.sheet(.works), in: spreadsheet).last == [lab2.id.uuidString, "Lab 2", "Lab"])

        _ = try await world.session.addWork(subjectID: subject.id, name: "Coursework", kind: .individual)
        await #expect(throws: TeacherSessionError.secondIndividualWork) {
            try await world.session.addWork(subjectID: subject.id, name: "Project", kind: .individual)
        }
        await #expect(throws: TeacherSessionError.emptyName) {
            try await world.session.addWork(subjectID: subject.id, name: "  ", kind: .lab)
        }
    }

    @Test func preparedQuestionsAddAndRemove() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(works: [["", "Lab 1", "lab"]])
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)

        let question = try await world.session.addPreparedQuestion(subjectID: subject.id, workID: lab1.id, text: "What is a closure?")
        #expect(world.sheets.rows(world.sheet(.questions), in: spreadsheet).last == [question.id.uuidString, lab1.id.uuidString, "What is a closure?"])

        try await world.session.removePreparedQuestion(subjectID: subject.id, questionID: question.id)
        #expect(!world.sheets.rows(world.sheet(.questions), in: spreadsheet).contains { $0.first == question.id.uuidString })
        #expect(world.session.preparedQuestions(subjectID: subject.id, workID: lab1.id).isEmpty)

        await #expect(throws: TeacherSessionError.unknownWork) {
            try await world.session.addPreparedQuestion(subjectID: subject.id, workID: UUID(), text: "What is a closure?")
        }
    }

    @Test func offlineEditIsPendingThenSynced() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.isOffline = true
        let writesBefore = world.sheets.writeCount

        let student = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)

        #expect(world.sheets.writeCount == writesBefore)
        #expect(world.session.hasPendingChanges(subjectID: subject.id))

        world.sheets.isOffline = false
        try await world.session.syncNow()

        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).contains { $0.first == student.id.uuidString })
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func pushBeforePull() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.isOffline = true
        _ = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        world.sheets.teacherAppendRow(["", "Melnyk Petro", "21-1"], sheet: world.sheet(.students), in: spreadsheet)

        world.sheets.isOffline = false
        try await world.session.syncNow()

        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Bondar Oksana", "Melnyk Petro"])
    }

    @Test func retriedPushDoesNotDuplicate() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.failNextWriteAfterApplying = true

        let student = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        #expect(world.session.hasPendingChanges(subjectID: subject.id))

        try await world.session.syncNow()

        let rows = world.sheets.rows(world.sheet(.students), in: spreadsheet)
        #expect(rows.filter { $0.first == student.id.uuidString }.count == 1)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }
}
