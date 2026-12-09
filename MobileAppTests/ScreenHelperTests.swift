import Foundation
import Testing
@testable import MobileApp

@MainActor
struct ScreenHelperTests {
    private func pair(in subjectID: UUID) -> Pair {
        Pair(subjectID: subjectID, group: "21-1", subgroup: nil, workID: UUID(), startedAt: Date(timeIntervalSince1970: 0))
    }

    @Test func launchPathOpensTheRunningPair() {
        let subject = Subject(id: UUID(), name: "Web development", connection: nil)
        let other = Subject(id: UUID(), name: "Databases", connection: nil)

        #expect(AppRouter.launchPath(pair: pair(in: subject.id), subjects: [other, subject]) == [.subject(subject.id), .pair])
    }

    @Test func launchPathIsEmptyWithoutAPair() {
        let subject = Subject(id: UUID(), name: "Web development", connection: nil)

        #expect(AppRouter.launchPath(pair: nil, subjects: [subject]).isEmpty)
    }

    @Test func launchPathIsEmptyWhenThePairsSubjectIsGone() {
        let other = Subject(id: UUID(), name: "Databases", connection: nil)

        #expect(AppRouter.launchPath(pair: pair(in: UUID()), subjects: [other]).isEmpty)
    }

    @Test func spreadsheetIDFromALink() {
        #expect(ConnectExistingSheet.spreadsheetID(from: "https://docs.google.com/spreadsheets/d/abc123/edit#gid=0")?.rawValue == "abc123")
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
}
