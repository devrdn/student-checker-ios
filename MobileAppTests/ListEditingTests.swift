import Foundation
import Testing
@testable import MobileApp

@MainActor
struct ListEditingTests {
    @Test func addStudentWritesRow() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()

        let student = try await world.session.addStudent(subjectID: subject.id, fullName: " Bondar  Oksana", group: "21-1", subgroup: "21-1/2")
        await world.session.waitForPushes()

        #expect(student.fullName == "Bondar Oksana")
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).last == [student.id.uuidString, "Bondar Oksana", "21-1", "21-1/2"])
        #expect(world.sheets.cell(world.sheet(.students), "C2", in: spreadsheet).content == .text("21-1"))
        #expect(world.session.students(subjectID: subject.id).contains(student))
    }

    @Test func addingAStudentTwiceAddsThemOnce() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()

        let first = try await world.session.addStudent(subjectID: subject.id, fullName: "Petrov Ivan", group: "21-1", subgroup: nil)
        let second = try await world.session.addStudent(subjectID: subject.id, fullName: "petrov ivan", group: "21-1", subgroup: nil)
        await world.session.waitForPushes()

        #expect(second.id == first.id)
        #expect(world.session.students(subjectID: subject.id).count == 1)
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).dropFirst().count == 1)
    }

    @Test func importingWithoutAGroupIsRefused() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject()

        await #expect(throws: TeacherSessionError.emptyGroup) {
            try await world.session.importStudents(subjectID: subject.id, fullNames: "Bondar Oksana", group: "  ", subgroup: nil)
        }
        #expect(world.session.students(subjectID: subject.id).isEmpty)
        #expect(world.session.pendingStudentIDs(subjectID: subject.id).isEmpty)
    }

    @Test func addingAStudentWithoutAGroupIsRefused() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject()

        await #expect(throws: TeacherSessionError.emptyGroup) {
            try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "   ", subgroup: nil)
        }
        #expect(world.session.students(subjectID: subject.id).isEmpty)
        #expect(world.session.pendingStudentIDs(subjectID: subject.id).isEmpty)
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
        await world.session.waitForPushes()

        #expect(added.map(\.fullName) == ["Melnyk Petro", "Shevchenko Taras"])
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).dropFirst().count == 3)
    }

    @Test func importedStudentsGoInOneBatch() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        let before = world.sheets.writeBatchCount

        let added = try await world.session.importStudents(subjectID: subject.id, fullNames: "Bondar Oksana\nMelnyk Petro\nShevchenko Taras", group: "21-1", subgroup: nil)
        await world.session.waitForPushes()

        #expect(world.sheets.writeBatches.dropFirst(before).filter { $0.contains(world.sheet(.students)) }.count == 1)
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).dropFirst().map { $0[0] } == added.map(\.id.uuidString))
    }

    @Test func backlogOver200OperationsIsSplitIntoRuns() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.isOffline = true
        let names = (1...250).map { "Student\($0) Taras" }.joined(separator: "\n")
        let added = try await world.session.importStudents(subjectID: subject.id, fullNames: names, group: "21-1", subgroup: nil)
        await world.session.waitForPushes()
        world.sheets.isOffline = false
        let before = world.sheets.writeBatchCount

        try await world.session.syncNow()

        #expect(world.sheets.writeBatches.dropFirst(before).filter { $0.contains(world.sheet(.students)) }.count == 2)
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).dropFirst().map { $0[0] } == added.map(\.id.uuidString))
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func addWorkAndRefuseSecondIndividual() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()

        let lab2 = try await world.session.addWork(subjectID: subject.id, name: "Lab 2", kind: .lab)
        await world.session.waitForPushes()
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
        await world.session.waitForPushes()
        #expect(world.sheets.rows(world.sheet(.questions), in: spreadsheet).last == [question.id.uuidString, lab1.id.uuidString, "What is a closure?"])

        try await world.session.removePreparedQuestion(subjectID: subject.id, questionID: question.id)
        await world.session.waitForPushes()
        #expect(!world.sheets.rows(world.sheet(.questions), in: spreadsheet).contains { $0.first == question.id.uuidString })
        #expect(world.session.preparedQuestions(subjectID: subject.id, workID: lab1.id).isEmpty)

        await #expect(throws: TeacherSessionError.unknownWork) {
            try await world.session.addPreparedQuestion(subjectID: subject.id, workID: UUID(), text: "What is a closure?")
        }
    }

    @Test func questionAddedAndRemovedOfflineLeavesNothing() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(works: [["", "Lab 1", "lab"]])
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        world.sheets.isOffline = true
        let question = try await world.session.addPreparedQuestion(subjectID: subject.id, workID: lab1.id, text: "What is a closure?")
        try await world.session.removePreparedQuestion(subjectID: subject.id, questionID: question.id)
        await world.session.waitForPushes()
        world.sheets.isOffline = false
        let before = world.sheets.writeBatchCount

        try await world.session.syncNow()

        #expect(world.sheets.rows(world.sheet(.questions), in: spreadsheet).count == 1)
        #expect(!world.sheets.writeBatches.dropFirst(before).contains { $0.contains(world.sheet(.questions)) })
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func offlineEditIsPendingThenSynced() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.isOffline = true
        let writesBefore = world.sheets.writeBatchCount

        let student = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        await world.session.waitForPushes()

        #expect(world.sheets.writeBatchCount == writesBefore)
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
        await world.session.waitForPushes()
        world.sheets.teacherAppendRow(["", "Melnyk Petro", "21-1"], sheet: world.sheet(.students), in: spreadsheet)

        world.sheets.isOffline = false
        try await world.session.syncNow()

        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Bondar Oksana", "Melnyk Petro"])
    }

    @Test func retriedPushDoesNotDuplicate() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.failNextBatchAfterApplying = true

        let student = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        await world.session.waitForPushes()
        #expect(world.session.hasPendingChanges(subjectID: subject.id))

        try await world.session.syncNow()

        let rows = world.sheets.rows(world.sheet(.students), in: spreadsheet)
        #expect(rows.filter { $0.first == student.id.uuidString }.count == 1)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func reconnectPushesPendingChangesThenPulls() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject()
        world.sheets.isOffline = true
        let student = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        await world.session.waitForPushes()
        try world.session.disconnect(subjectID: subject.id)
        world.sheets.isOffline = false

        let other = world.sheets.makeSpreadsheet(title: "Group 21")
        let studentsSheet = world.sheet(.students)
        world.sheets.addTeacherSheet(studentsSheet, rows: [["ID", "Full Name", "Group", "Subgroup"], ["", "Melnyk Petro", "21-1"]], in: other)
        try await world.session.connectToExistingSpreadsheet(subjectID: subject.id, spreadsheetID: other)

        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Bondar Oksana", "Melnyk Petro"])
        let rows = world.sheets.rows(studentsSheet, in: other)
        #expect(rows.filter { $0.first == student.id.uuidString } == [[student.id.uuidString, "Bondar Oksana", "21-1"]])
        #expect(rows.count == 3)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func editDuringSyncIsKept() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Melnyk Petro", "21-1"]])

        let sync = Task { try await world.session.syncNow() }
        await Task.yield()
        let student = try await world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        try await sync.value
        await world.session.waitForPushes()

        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Bondar Oksana", "Melnyk Petro"])
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet).filter { $0.first == student.id.uuidString }.count == 1)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }

    @Test func concurrentEditsAreEachWrittenOnce() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()

        async let first = world.session.addStudent(subjectID: subject.id, fullName: "Bondar Oksana", group: "21-1", subgroup: nil)
        async let second = world.session.addStudent(subjectID: subject.id, fullName: "Melnyk Petro", group: "21-1", subgroup: nil)
        let students = try await [first, second]
        await world.session.waitForPushes()

        let rows = world.sheets.rows(world.sheet(.students), in: spreadsheet)
        for student in students {
            #expect(rows.filter { $0.first == student.id.uuidString }.count == 1)
        }
        #expect(rows.count == 3)
        #expect(!world.session.hasPendingChanges(subjectID: subject.id))
    }
}
