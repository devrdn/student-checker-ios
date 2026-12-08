import Foundation
import Testing
@testable import MobileApp

@MainActor
struct IDMatchingTests {
    /// Students Shevchenko (Summary row 4) and Antonenko (row 3); Works Lab 1 (column D), Coursework and Lab 2,
    /// so the Summary's columns D…G are Lab 1, Lab 2, Lab Total and Coursework.
    private func setUp() async throws -> (world: TestWorld, subject: Subject, spreadsheet: SpreadsheetID, shevchenko: Student, lab1: Work) {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(
            students: [["", "Shevchenko Taras", "21-1"], ["", "Antonenko Ivan", "21-2"]],
            works: [["", "Lab 1", "Lab"], ["", "Coursework", "Individual"], ["", "Lab 2", "Lab"]]
        )
        let session = world.session
        let shevchenko = try #require(session.students(subjectID: subject.id).first { $0.fullName == "Shevchenko Taras" })
        let lab1 = try #require(session.works(subjectID: subject.id).first { $0.name == "Lab 1" })
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab1.id)
        return (world, subject, spreadsheet, shevchenko, lab1)
    }

    private func retyped(_ id: UUID) -> CellContent {
        .text("  \(id.uuidString.lowercased()) ")
    }

    @Test func retypedStudentIDKeepsStudent() async throws {
        let (world, subject, spreadsheet, shevchenko, _) = try await setUp()
        world.sheets.teacherSetCell(retyped(shevchenko.id), "A2", sheet: world.sheet(.students), in: spreadsheet)
        let writesBefore = world.sheets.writeBatchCount

        try await world.session.syncNow()

        let students = world.session.students(subjectID: subject.id)
        #expect(students.count == 2)
        #expect(students.contains { $0.id == shevchenko.id })
        #expect(world.sheets.cell(world.sheet(.students), "A2", in: spreadsheet).content == retyped(shevchenko.id))
        #expect(world.sheets.writeBatchCount == writesBefore)
    }

    @Test func retypedSummaryRowIDKeepsRow() async throws {
        let (world, _, spreadsheet, shevchenko, _) = try await setUp()
        let summary = world.sheet(.summary)
        world.sheets.teacherSetCell(retyped(shevchenko.id), "A4", sheet: summary, in: spreadsheet)
        world.sheets.teacherSetCell(.number(9), "E4", sheet: summary, in: spreadsheet)

        _ = try await world.session.recordDefense(studentID: shevchenko.id, questions: [], grade: 7, note: "")
        await world.session.waitForPushes()

        #expect(world.sheets.cell(summary, "D4", in: spreadsheet).content == .number(7))
        #expect(world.sheets.cell(summary, "E4", in: spreadsheet).content == .number(9))
        #expect(world.sheets.rows(summary, in: spreadsheet).count == 4)
        #expect(world.sheets.cell(summary, "A4", in: spreadsheet).content == retyped(shevchenko.id))
    }

    @Test func retypedSummaryColumnIDKeepsColumn() async throws {
        let (world, _, spreadsheet, _, lab1) = try await setUp()
        let summary = world.sheet(.summary)
        world.sheets.teacherSetCell(retyped(lab1.id), "D1", sheet: summary, in: spreadsheet)
        world.sheets.teacherSetCell(.number(9), "D3", sheet: summary, in: spreadsheet)

        try await world.session.syncNow()

        #expect(world.sheets.cell(summary, "D3", in: spreadsheet).content == .number(9))
        #expect(world.sheets.rows(summary, in: spreadsheet)[1] == ["", "Full Name", "Group", "Lab 1", "Lab 2", "Lab Total", "Coursework"])
        #expect(world.sheets.cell(summary, "F3", in: spreadsheet).content == .formula("=IFERROR(AVERAGE(D3:E3),\"\")"))
        #expect(world.sheets.cell(summary, "D1", in: spreadsheet).content == retyped(lab1.id))
    }

    @Test func retypedWorkIDInQuestionStaysAsTyped() async throws {
        let (world, subject, spreadsheet, _, lab1) = try await setUp()
        let questions = world.sheet(.questions)
        world.sheets.teacherAppendRow(["", "", "What is a closure?"], sheet: questions, in: spreadsheet)
        world.sheets.teacherSetCell(retyped(lab1.id), "B2", sheet: questions, in: spreadsheet)

        try await world.session.syncNow()

        #expect(world.sheets.cell(questions, "B2", in: spreadsheet).content == retyped(lab1.id))
        let prepared = world.session.preparedQuestions(subjectID: subject.id, workID: lab1.id)
        #expect(prepared.count == 1)
        guard case .text(let written) = world.sheets.cell(questions, "A2", in: spreadsheet).content else {
            Issue.record("column A should hold a new ID")
            return
        }
        #expect(UUID(uuidString: written) == prepared.first?.id)
    }

    @Test func retypedQuestionIDStaysAsTypedWhenWorkIsNamed() async throws {
        let (world, _, spreadsheet, _, lab1) = try await setUp()
        let questions = world.sheet(.questions)
        let id = UUID()
        world.sheets.teacherAppendRow(["", "Lab 1", "What is a closure?"], sheet: questions, in: spreadsheet)
        world.sheets.teacherSetCell(retyped(id), "A2", sheet: questions, in: spreadsheet)

        try await world.session.syncNow()

        #expect(world.sheets.cell(questions, "A2", in: spreadsheet).content == retyped(id))
        #expect(world.sheets.cell(questions, "B2", in: spreadsheet).content == .id(lab1.id))
    }
}
