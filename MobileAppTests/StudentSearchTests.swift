import Foundation
import Testing
@testable import MobileApp

@MainActor
struct StudentSearchTests {
    private func subjectWithStudents() async throws -> (world: TestWorld, subjectID: UUID, spreadsheet: SpreadsheetID) {
        let world = try TestWorld()
        let (subject, spreadsheet) = try await world.connectedSubject(students: [
            ["", "Shevchenko Taras", "21-1", "21-1/1"],
            ["", "Kovalenko Olha", "21-1", "21-1/2"],
            ["", "Bondarenko Ivan", "21-2"],
            ["", "Antonenko Taras", "21-2"],
            ["", "Koval Petro", "21-1", "21-1/1"],
        ])
        return (world, subject.id, spreadsheet)
    }

    @Test func findsByAnyPartCaseInsensitive() async throws {
        let (world, id, _) = try await subjectWithStudents()
        func names(_ query: String) -> [String] {
            world.session.searchStudents(subjectID: id, query: query, group: nil, subgroup: nil).map(\.fullName)
        }
        #expect(names("shev") == ["Shevchenko Taras"])
        #expect(names("TARAS") == ["Antonenko Taras", "Shevchenko Taras"])
        #expect(names("tar shev") == ["Shevchenko Taras"])
        #expect(names("xyz") == [])
    }

    @Test func findsIgnoringDiacritics() async throws {
        let world = try TestWorld()
        let (subject, _) = try await world.connectedSubject(students: [
            ["", "Šimonová Jana", "21-1"],
            ["", "Shevchenko Taras", "21-1"],
        ])
        func names(_ query: String) -> [String] {
            world.session.searchStudents(subjectID: subject.id, query: query, group: nil, subgroup: nil).map(\.fullName)
        }
        #expect(names("simo") == ["Šimonová Jana"])
        #expect(names("SIMONOVA jan") == ["Šimonová Jana"])
    }

    @Test func groupFirstThenRestOfSubject() async throws {
        let (world, id, _) = try await subjectWithStudents()
        let all = world.session.searchStudents(subjectID: id, query: "ko", group: "21-2", subgroup: nil).map(\.fullName)
        #expect(all == ["Antonenko Taras", "Bondarenko Ivan", "Koval Petro", "Kovalenko Olha", "Shevchenko Taras"])
        let koval = world.session.searchStudents(subjectID: id, query: "koval", group: "21-2", subgroup: nil).map(\.fullName)
        #expect(koval == ["Koval Petro", "Kovalenko Olha"])
    }

    @Test func subgroupFirst() async throws {
        let (world, id, _) = try await subjectWithStudents()
        let result = world.session.searchStudents(subjectID: id, query: "", group: "21-1", subgroup: "21-1/1").map(\.fullName)
        #expect(result == ["Koval Petro", "Shevchenko Taras", "Antonenko Taras", "Bondarenko Ivan", "Kovalenko Olha"])
    }

    @Test func emptyQueryReturnsEveryoneGroupFirst() async throws {
        let (world, id, _) = try await subjectWithStudents()
        let result = world.session.searchStudents(subjectID: id, query: "  ", group: "21-2", subgroup: nil).map(\.fullName)
        #expect(result == ["Antonenko Taras", "Bondarenko Ivan", "Koval Petro", "Kovalenko Olha", "Shevchenko Taras"])
    }

    @Test func removedStudentNotFound() async throws {
        let (world, id, spreadsheet) = try await subjectWithStudents()
        world.sheets.teacherDeleteRow(at: 1, sheet: world.sheet(.students), in: spreadsheet)
        try await world.session.syncNow()
        #expect(world.session.searchStudents(subjectID: id, query: "shev", group: nil, subgroup: nil).isEmpty)
    }
}
