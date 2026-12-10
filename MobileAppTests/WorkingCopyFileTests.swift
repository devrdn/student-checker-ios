import Foundation
import Testing
@testable import MobileApp

@MainActor
struct WorkingCopyFileTests {
    private let subjectID = UUID()

    private func write(_ json: String) throws -> URL {
        let url = try TestWorld.makeTemporaryDirectory().appendingPathComponent("working-copy.json")
        try Data(json.utf8).write(to: url)
        return url
    }

    /// Today's shape: what the encoder writes for one Subject, minus `version`, `lastHousekeeping` and the outbox.
    private func oldFile() -> String {
        """
        {"subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming"},
         "students": [], "works": [], "questions": [], "defenses": []}]}
        """
    }

    @Test func fileSavedBeforeVersioningOpens() throws {
        let url = try write(oldFile())
        let world = try TestWorld(store: FileWorkingCopyStore(url: url))

        #expect(world.session.subjects.map(\.id) == [subjectID])
        #expect(world.session.pendingChangeCount(subjectID: subjectID) == 0)
    }

    /// What the Plan 4 build saved: version 1, with changes still waiting for the spreadsheet.
    @Test func version1FileOpensWithItsPendingChanges() throws {
        let studentID = UUID()
        let workID = UUID()
        let url = try write("""
        {"version": 1, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming"},
         "students": [{"id": "\(studentID.uuidString)", "fullName": "Petrov Ivan", "group": "21-1"}],
         "works": [{"id": "\(workID.uuidString)", "name": "Lab 1", "kind": "Lab"}], "questions": [], "defenses": [],
         "outbox": [{"upsertStudent": {"_0": "\(studentID.uuidString)"}},
                    {"refreshSummaryCell": {"studentID": "\(studentID.uuidString)", "workID": "\(workID.uuidString)"}}]}]}
        """)
        let world = try TestWorld(store: FileWorkingCopyStore(url: url))

        #expect(world.session.subjects.map(\.id) == [subjectID])
        #expect(world.session.students(subjectID: subjectID).map(\.id) == [studentID])
        #expect(world.session.pendingChangeCount(subjectID: subjectID) == 2)
        #expect(world.session.removedStudents(subjectID: subjectID).isEmpty)
    }

    /// What the Plan 4 build saved during a pair: version 1, a running `pair`, and a change still waiting. The Subject
    /// opens with its change, and the pair is gone: the next save leaves it out.
    @Test func version1FileWithAPairOpens() async throws {
        let studentID = UUID()
        let workID = UUID()
        let url = try write("""
        {"version": 1, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming"},
         "students": [{"id": "\(studentID.uuidString)", "fullName": "Petrov Ivan", "group": "21-1"}],
         "works": [{"id": "\(workID.uuidString)", "name": "Lab 1", "kind": "Lab"}], "questions": [], "defenses": [],
         "outbox": [{"upsertStudent": {"_0": "\(studentID.uuidString)"}}]}],
         "pair": {"subjectID": "\(subjectID.uuidString)", "group": "21-1", "workID": "\(workID.uuidString)",
                  "startedAt": 786000000}}
        """)
        let store = FileWorkingCopyStore(url: url)
        let world = try TestWorld(store: store)

        #expect(world.session.subjects.map(\.id) == [subjectID])
        #expect(world.session.pendingChangeCount(subjectID: subjectID) == 1)

        try world.session.createSubject(name: "Databases")
        try await store.flush()
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(json["pair"] == nil)
    }

    /// A version-2 file saved before the "Sync Automatically" switch existed has no key for it: the switch is on.
    @Test func version2FileWithoutTheSyncSwitchOpensWithAutomaticSyncOn() throws {
        let url = try write("""
        {"version": 2, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming"},
         "students": [], "works": [], "questions": [], "defenses": []}]}
        """)
        let world = try TestWorld(store: FileWorkingCopyStore(url: url))

        #expect(world.session.subjects.map(\.id) == [subjectID])
        #expect(world.session.syncsAutomatically)
    }

    /// The old Summary as the Plan 5 build left it.
    private let oldSummary = [["ID", "", "", "LAB_TOTAL"], ["", "Full Name", "Group", "Lab Total"]]

    /// A spreadsheet a version-2 app made or took over: the four service sheets titled `prefix` as that app did
    /// ("<prefix> - <Sheet>", or "<Sheet>" without one) and the old Summary.
    private func legacySpreadsheet(prefix: String?) -> (sheets: InMemorySubjectSpreadsheet, id: SpreadsheetID) {
        let sheets = InMemorySubjectSpreadsheet()
        let id = sheets.makeSpreadsheet(title: prefix == nil ? "Programming" : "Teaching")
        for kind in SheetKind.allCases {
            sheets.addTeacherSheet(SpreadsheetConnection.title(of: kind, prefix: prefix, style: .spaced), rows: kind.headerRows, in: id)
        }
        sheets.addTeacherSheet("Summary", rows: oldSummary, in: id)
        return (sheets, id)
    }

    private func savedVersion(_ url: URL) throws -> Int? {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return json?["version"] as? Int
    }

    /// A version-2 file's connection has no title style: its sheets keep the titles they had.
    @Test func version2FileKeepsItsSheetTitles() async throws {
        let (sheets, spreadsheet) = legacySpreadsheet(prefix: nil)
        sheets.teacherAppendRow(["", "Petrov Ivan", "21-1"], sheet: "Students", in: spreadsheet)
        let url = try write("""
        {"version": 2, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming",
          "connection": {"spreadsheetID": {"rawValue": "\(spreadsheet.rawValue)"}}},
         "students": [], "works": [], "questions": [], "defenses": []}]}
        """)
        let store = FileWorkingCopyStore(url: url)
        let world = try TestWorld(sheets: sheets, store: store)

        try await world.session.syncNow()

        #expect(world.session.students(subjectID: subjectID).map(\.fullName) == ["Petrov Ivan"])
        #expect(sheets.rows("Programming-21-1", in: spreadsheet).dropFirst(2).map { $0[1] } == ["Petrov Ivan"])
        #expect(sheets.rows("Summary", in: spreadsheet) == oldSummary)
        #expect(sheets.sheetTitles(of: spreadsheet) == ["Students", "Works", "Questions", "Journal", "Summary", "Programming-21-1"])
        try await store.flush()
        #expect(try savedVersion(url) == 3)
    }

    @Test func version2FileWithAPrefixedConnection() async throws {
        let (sheets, spreadsheet) = legacySpreadsheet(prefix: "Programming")
        sheets.teacherAppendRow(["", "Petrov Ivan", "21-1"], sheet: "Programming - Students", in: spreadsheet)
        let url = try write("""
        {"version": 2, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming",
          "connection": {"spreadsheetID": {"rawValue": "\(spreadsheet.rawValue)"}, "sheetPrefix": "Programming"}},
         "students": [], "works": [], "questions": [], "defenses": []}]}
        """)
        let world = try TestWorld(sheets: sheets, store: FileWorkingCopyStore(url: url))

        try await world.session.syncNow()

        #expect(world.session.students(subjectID: subjectID).map(\.fullName) == ["Petrov Ivan"])
        #expect(sheets.rows("Programming - Students", in: spreadsheet).dropFirst().map { $0[1] } == ["Petrov Ivan"])
        #expect(sheets.rows("Programming-21-1", in: spreadsheet).dropFirst(2).map { $0[1] } == ["Petrov Ivan"])
        #expect(sheets.sheetTitles(of: spreadsheet) == ["Programming - Students", "Programming - Works", "Programming - Questions",
                                                       "Programming - Journal", "Summary", "Programming-21-1"])
    }

    /// Updating the app with a cell of the old Summary still to write: it lands on the Group sheet, and the Summary
    /// stays as it was.
    @Test func version2FileWithAPendingCellPushesToTheGroupSheet() async throws {
        let studentID = UUID()
        let workID = UUID()
        let defenseID = UUID()
        let (sheets, spreadsheet) = legacySpreadsheet(prefix: nil)
        sheets.teacherAppendRow([studentID.uuidString, "Petrov Ivan", "21-1"], sheet: "Students", in: spreadsheet)
        sheets.teacherAppendRow([workID.uuidString, "Lab 1", "Lab"], sheet: "Works", in: spreadsheet)
        let url = try write("""
        {"version": 2, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "name": "Programming",
          "connection": {"spreadsheetID": {"rawValue": "\(spreadsheet.rawValue)"}}},
         "students": [{"id": "\(studentID.uuidString)", "fullName": "Petrov Ivan", "group": "21-1"}],
         "works": [{"id": "\(workID.uuidString)", "name": "Lab 1", "kind": "Lab"}], "questions": [],
         "defenses": [{"id": "\(defenseID.uuidString)", "studentID": "\(studentID.uuidString)",
                       "workID": "\(workID.uuidString)", "recordedAt": 811166400, "askedQuestions": [], "grade": 8,
                       "note": ""}],
         "outbox": [{"refreshSummaryCell": {"studentID": "\(studentID.uuidString)", "workID": "\(workID.uuidString)"}}]}]}
        """)
        let world = try TestWorld(sheets: sheets, store: FileWorkingCopyStore(url: url))
        #expect(world.session.pendingChangeCount(subjectID: subjectID) == 1)

        try await world.session.syncNow()

        #expect(sheets.rows("Programming-21-1", in: spreadsheet).dropFirst(2) == [[studentID.uuidString, "Petrov Ivan", "8"]])
        #expect(sheets.cell("Programming-21-1", "C3", in: spreadsheet).content == .number(8))
        #expect(sheets.rows("Summary", in: spreadsheet) == oldSummary)
        #expect(world.session.pendingChangeCount(subjectID: subjectID) == 0)
    }

    @Test func savedFileCarriesItsVersion() async throws {
        let url = try write(oldFile())
        let store = FileWorkingCopyStore(url: url)
        let world = try TestWorld(store: store)

        try world.session.createSubject(name: "Databases")
        try await store.flush()

        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(json["version"] as? Int == 3)
    }

    @Test func fileFromANewerVersionIsRefused() throws {
        let newer = "{\"version\": 4, \"subjects\": []}"
        let url = try write(newer)

        #expect(throws: WorkingCopyError.savedByNewerVersion(4)) {
            try TestWorld(store: FileWorkingCopyStore(url: url))
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == newer)
        #expect(WorkingCopyError.savedByNewerVersion(4).localizedDescription
            == "This data was saved by a newer version of the app. Update the app to open it.")
    }

    /// A newer app may change the shape of nested items: here the Subject's required `name` is gone. The version must
    /// be read before the shape, or the refusal never comes.
    @Test func fileFromANewerVersionWithAnUnknownShapeIsRefused() throws {
        let newer = """
        {"version": 4, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "title": "Programming"}}]}
        """
        let url = try write(newer)

        #expect(throws: WorkingCopyError.savedByNewerVersion(4)) {
            try TestWorld(store: FileWorkingCopyStore(url: url))
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == newer)
    }
}
