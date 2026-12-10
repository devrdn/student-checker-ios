import Foundation
import Testing
@testable import MobileApp

/// The spec's Device footprint budgets on the reference data set, as a regression guard on the simulator (the budgets
/// themselves are confirmed on a real device). Each time is the median of five runs.
@MainActor
@Suite(.serialized)
struct PerformanceTests {
    @MainActor private struct Setup {
        let world: TestWorld
        let data: ReferenceDataSet
        /// Where the file store keeps the working copy.
        let file: URL
        var session: TeacherSession { world.session }
    }

    private func setUp() async throws -> Setup {
        let file = try TestWorld.makeTemporaryDirectory().appendingPathComponent("working-copy.json")
        let (world, data) = try await TestWorld.withReferenceDataSet(store: FileWorkingCopyStore(url: file))
        return Setup(world: world, data: data, file: file)
    }

    private func medianOfFiveRuns(_ body: () async throws -> Void) async rethrows -> Duration {
        let clock = ContinuousClock()
        var durations: [Duration] = []
        for _ in 0..<5 {
            let start = clock.now
            try await body()
            durations.append(clock.now - start)
        }
        return durations.sorted()[2]
    }

    @Test func searchPerKeystrokeUnder50ms() async throws {
        let s = try await setUp()
        for query in ["s", "sh", "she", "shev"] {
            var found: [Student] = []
            let time = await medianOfFiveRuns {
                found = s.session.searchStudents(subjectID: s.data.subject.id, query: query, group: "21-1", subgroup: nil)
            }
            #expect(found.contains { $0.fullName == "Shevchenko Taras" })
            #expect(time < .milliseconds(50), "searching \"\(query)\" took \(time)")
        }
    }

    @Test func recordingADefenseUnder100ms() async throws {
        let s = try await setUp()
        let work = try #require(s.data.works.last)
        let question = try #require(s.session.preparedQuestions(subjectID: s.data.subject.id, workID: work.id).first)
        let student = s.data.students[0]
        let time = try await medianOfFiveRuns {
            _ = try await s.session.recordDefense(
                subjectID: s.data.subject.id, workID: work.id, studentID: student.id, questions: [AskedQuestionInput(source: .prepared(question.id), result: .half)], grade: 6, note: ""
            )
        }
        #expect(time < .milliseconds(100), "recording a Defense took \(time)")
    }

    /// Adding a Lab inserts a column into every Group sheet and rewrites every Student's Lab Total, so the layout work
    /// runs over 500 rows of 20 sheets and 30 columns with 3000 Defenses on the phone.
    @Test func addingALabToTheReferenceSubjectUnder300ms() async throws {
        let s = try await setUp()
        s.world.sheets.isOffline = false
        try await s.session.syncNow()
        let spreadsheet = try #require(s.session.subjects.first?.connection?.spreadsheetID)
        var added = 0
        let time = try await medianOfFiveRuns {
            added += 1
            _ = try await s.session.addWork(subjectID: s.data.subject.id, name: "Extra \(added)", kind: .lab)
            await s.session.waitForPushes()
        }
        let headers = s.world.sheets.rows(s.world.groupSheet(s.data.students[0].group), in: spreadsheet)[1]
        #expect((1...5).allSatisfy { headers.contains("Extra \($0)") })
        #expect(!s.session.hasPendingChanges(subjectID: s.data.subject.id))
        #expect(time < .milliseconds(50), "adding a Lab took \(time)")
    }

    /// Each run records one Defense and pushes it: its Journal row and its Group sheet cell, with 500 Students, 30 Works
    /// and 3000 Defenses on the phone.
    @Test func pushingOneDefenseOfTheReferenceSubjectUnder100ms() async throws {
        let s = try await setUp()
        s.world.sheets.isOffline = false
        try await s.session.syncNow()
        let work = s.data.works[0]
        let question = try #require(s.session.preparedQuestions(subjectID: s.data.subject.id, workID: work.id).first)
        let student = s.data.students[0]
        let spreadsheet = try #require(s.session.subjects.first?.connection?.spreadsheetID)
        let journalRows = { s.world.sheets.rows(s.world.sheet(.journal), in: spreadsheet).count }
        let rowsBefore = journalRows()
        let time = try await medianOfFiveRuns {
            s.world.now = s.world.now.addingTimeInterval(60)
            _ = try await s.session.recordDefense(
                subjectID: s.data.subject.id, workID: work.id, studentID: student.id, questions: [AskedQuestionInput(source: .prepared(question.id), result: .answered)], grade: 8, note: ""
            )
            await s.session.waitForPushes()
        }
        #expect(!s.session.hasPendingChanges(subjectID: s.data.subject.id))
        #expect(journalRows() == rowsBefore + 5)
        #expect(time < .milliseconds(50), "pushing a Defense took \(time)")
    }

    /// Every Student of the Subject with a mark per Work: 500 rows of 30 marks over 3000 Defenses.
    @Test func rosterOfTheReferenceSubjectUnder50ms() async throws {
        let s = try await setUp()
        var rows: [RosterRow] = []
        let time = await medianOfFiveRuns {
            rows = s.session.roster(subjectID: s.data.subject.id, choice: nil, query: "")
        }
        #expect(rows.count == 500)
        #expect(rows.allSatisfy { $0.marks.count == 30 })
        #expect(rows.flatMap(\.marks).map(\.attempts).reduce(0, +) == 3000)
        #expect(time < .milliseconds(50), "the roster took \(time)")
    }

    @Test func studentScreenOfTheReferenceSubjectUnder50ms() async throws {
        let s = try await setUp()
        let student = s.data.students[0]
        var byWork: [WorkDefenses] = []
        let time = await medianOfFiveRuns {
            byWork = s.session.studentDefenses(subjectID: s.data.subject.id, studentID: student.id)
        }
        let marks = try #require(s.session.roster(subjectID: s.data.subject.id, choice: nil, query: "").first { $0.student.id == student.id }?.marks)
        #expect(byWork.map(\.workID) == marks.map(\.work.id))
        #expect(byWork.map(\.defenses.count) == marks.map(\.attempts))
        #expect(time < .milliseconds(50), "the Student screen took \(time)")
    }

    @Test func loadingTheWorkingCopyUnder1s() async throws {
        let s = try await setUp()
        try await s.world.store.flush()
        let time = try await medianOfFiveRuns { try await s.world.restart() }
        #expect(s.session.subjects.map(\.id) == [s.data.subject.id])
        #expect(time < .seconds(1), "loading the working copy took \(time)")
    }

    @Test func workingCopyUnder2MB() async throws {
        let s = try await setUp()
        try await s.world.store.flush()
        let size = try #require(try FileManager.default.attributesOfItem(atPath: s.file.path)[.size] as? Int)
        #expect(size < 2_000_000, "the working copy takes \(size) bytes")
    }
}
