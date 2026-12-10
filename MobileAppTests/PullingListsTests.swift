import Foundation
import Testing
@testable import MobileApp

@MainActor
struct PullingListsTests {
    @Test func handAddedStudentsGetIDsAndSortBySurname() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [
            ["", "Shevchenko Taras", "21-1", "21-1/1"],
            ["", "Antonenko Ivan", "21-2"],
            ["", "kovalenko Olha", "21-1", "21-1/2"],
        ])
        let students = world.session.students(subjectID: subject.id)
        #expect(students.map(\.fullName) == ["Antonenko Ivan", "kovalenko Olha", "Shevchenko Taras"])

        let rows = world.sheets.rows(world.sheet(.students), in: spreadsheet)
        #expect(rows.count == 4)
        for row in rows.dropFirst() {
            let student = try #require(students.first { $0.fullName == row[1] })
            #expect(row[0] == student.id.uuidString)
        }
    }

    @Test func handAddedRowsGetTheirIDsInOneBatch() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject()
        world.sheets.teacherAppendRow(["", "Shevchenko Taras", "21-1"], sheet: world.sheet(.students), in: spreadsheet)
        world.sheets.teacherAppendRow(["", "Antonenko Ivan", "21-2"], sheet: world.sheet(.students), in: spreadsheet)
        world.sheets.teacherAppendRow(["", "Lab 1", "Lab"], sheet: world.sheet(.works), in: spreadsheet)
        world.sheets.teacherAppendRow(["", "lab 1", "What is a closure?"], sheet: world.sheet(.questions), in: spreadsheet)
        let before = world.sheets.writeBatchCount

        try await world.session.syncNow()

        let lists: Set<String> = [world.sheet(.students), world.sheet(.works), world.sheet(.questions)]
        #expect(world.sheets.writeBatches.dropFirst(before).filter { !$0.isDisjoint(with: lists) } == [lists])
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        #expect(world.sheets.rows(world.sheet(.questions), in: spreadsheet)[1][1] == lab1.id.uuidString)
    }

    @Test func failedIDBatchKeepsLists() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Antonenko Ivan", "21-1"]])
        world.sheets.teacherAppendRow(["", "Bondar Oksana", "21-1"], sheet: world.sheet(.students), in: spreadsheet)
        world.sheets.teacherAppendRow(["", "Lab 1", "Lab"], sheet: world.sheet(.works), in: spreadsheet)
        world.sheets.failNextBatchBeforeApplying = true

        await #expect(throws: GatewayError.offline) { try await world.session.syncNow() }

        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Antonenko Ivan"])
        #expect(world.session.works(subjectID: subject.id).isEmpty)
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet)[2][0] == "")
        try await world.session.syncNow()
        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Antonenko Ivan", "Bondar Oksana"])
    }

    @Test func pullReadsTheThreeListsInOneRequest() async throws {
        let world = try TestWorld()
        let (_, _) = try await world.connectedSubject()
        let before = world.sheets.readCount

        try await world.session.syncNow()

        let reads = Array(world.sheets.reads.dropFirst(before))
        #expect(reads.filter { $0 == [world.sheet(.students), world.sheet(.works), world.sheet(.questions)].joined(separator: ", ") }.count == 1)
        #expect(!reads.contains(world.sheet(.students)))
    }

    @Test func failedSummaryLayoutOnPullLeavesTheListsAsTheyWere() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1"]])
        // A Work row that already has its ID, so the only request the pull writes is the Group sheet's layout.
        let lab = UUID()
        world.sheets.teacherAppendRow([lab.uuidString, "Lab 1", "Lab"], sheet: world.sheet(.works), in: spreadsheet)
        world.sheets.failNextBatchBeforeApplying = true

        await #expect(throws: GatewayError.offline) { try await world.session.syncNow() }

        #expect(world.session.works(subjectID: subject.id).isEmpty)
        try await world.session.syncNow()
        #expect(world.session.works(subjectID: subject.id).map(\.id) == [lab])
        #expect(world.sheets.rows(world.groupSheet("21-1"), in: spreadsheet)[0].contains(lab.uuidString))
    }

    @Test func groupsAndSubgroupsComeFromStudents() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject(students: [
            ["", "A One", "21-10"], ["", "B Two", "21-2"], ["", "C Three", "21-1", "21-1/2"],
            ["", "D Four", "21-1", "21-1/1"], ["", "E Five", "21-1", "21-1/1"],
        ])
        #expect(world.session.groups(subjectID: subject.id) == ["21-1", "21-2", "21-10"])
        #expect(world.session.subgroups(subjectID: subject.id, group: "21-1") == ["21-1/1", "21-1/2"])
    }

    @Test func renameAndMoveKeepIdentity() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1", "21-1/1"]])
        let before = try #require(world.session.students(subjectID: subject.id).first)

        world.sheets.teacherSetRow([before.id.uuidString, "Shevchenko-Bondar Taras", "21-2", ""], at: 1, sheet: world.sheet(.students), in: spreadsheet)
        try await world.session.syncNow()

        let students = world.session.students(subjectID: subject.id)
        #expect(students.count == 1)
        #expect(students[0].id == before.id)
        #expect(students[0].fullName == "Shevchenko-Bondar Taras")
        #expect(students[0].group == "21-2")
        #expect(students[0].subgroup == nil)
    }

    @Test func removedStudentDisappears() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Antonenko Ivan", "21-1"], ["", "Bondar Oksana", "21-1"]])
        world.sheets.teacherDeleteRow(at: 1, sheet: world.sheet(.students), in: spreadsheet)
        try await world.session.syncNow()
        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Bondar Oksana"])
    }

    @Test func duplicateIDGetsNewID() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Shevchenko Taras", "21-1"]])
        let original = try #require(world.session.students(subjectID: subject.id).first)

        world.sheets.teacherAppendRow([original.id.uuidString, "Melnyk Petro", "21-1"], sheet: world.sheet(.students), in: spreadsheet)
        try await world.session.syncNow()

        let students = world.session.students(subjectID: subject.id)
        #expect(students.count == 2)
        #expect(Set(students.map(\.id)).count == 2)
        let melnyk = try #require(students.first { $0.fullName == "Melnyk Petro" })
        #expect(melnyk.id != original.id)
        let rows = world.sheets.rows(world.sheet(.students), in: spreadsheet)
        #expect(rows[1][0] == original.id.uuidString)
        #expect(rows[2][0] == melnyk.id.uuidString)
    }

    @Test func messyRowsAreNormalized() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [
            ["", "  Bondar    Oksana ", " 21-1 "],
            ["", "   ", "21-1"],
            ["not-a-uuid", "Melnyk Petro", "21-1"],
        ])
        let students = world.session.students(subjectID: subject.id)
        #expect(students.map(\.fullName) == ["Bondar Oksana", "Melnyk Petro"])
        #expect(students[0].group == "21-1")
        #expect(world.sheets.rows(world.sheet(.students), in: spreadsheet)[3][0] == students[1].id.uuidString)
    }

    @Test func worksKeepSheetOrderAndKinds() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject(works: [
            ["", "Lab 2", "lab"], ["", "Coursework", "Individual"], ["", "Lab 1", ""], ["", "Project", "individual"],
        ])
        let works = world.session.works(subjectID: subject.id)
        #expect(works.map(\.name) == ["Lab 2", "Coursework", "Lab 1"])
        #expect(works.map(\.kind) == [.lab, .individual, .lab])
    }

    @Test func questionWorkNameIsResolved() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            works: [["", "Lab 1", "lab"]],
            questions: [["", "lab 1", "What is a closure?"], ["", "Lab 9", "Orphan"]]
        )
        let lab1 = try #require(world.session.works(subjectID: subject.id).first)
        let questions = world.session.preparedQuestions(subjectID: subject.id, workID: lab1.id)
        #expect(questions.map(\.text) == ["What is a closure?"])
        let row = world.sheets.rows(world.sheet(.questions), in: spreadsheet)[1]
        #expect(row[0] == questions[0].id.uuidString)
        #expect(row[1] == lab1.id.uuidString)
        #expect(world.session.skippedQuestionRows(subjectID: subject.id) == [.init(rowNumber: 3, reason: .unknownWork("Lab 9"))])
    }

    @Test func pullOfflineKeepsLists() async throws {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [["", "Antonenko Ivan", "21-1"]])
        world.sheets.teacherAppendRow(["", "Bondar Oksana", "21-1"], sheet: world.sheet(.students), in: spreadsheet)
        world.sheets.isOffline = true
        await #expect(throws: GatewayError.offline) {
            try await world.session.syncNow()
        }
        #expect(world.session.students(subjectID: subject.id).map(\.fullName) == ["Antonenko Ivan"])
    }
}
