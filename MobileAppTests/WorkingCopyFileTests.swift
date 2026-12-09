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

    @Test func savedFileCarriesItsVersion() async throws {
        let url = try write(oldFile())
        let store = FileWorkingCopyStore(url: url)
        let world = try TestWorld(store: store)

        try world.session.createSubject(name: "Databases")
        try await store.flush()

        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(json["version"] as? Int == 2)
    }

    @Test func fileFromANewerVersionIsRefused() throws {
        let newer = "{\"version\": 3, \"subjects\": []}"
        let url = try write(newer)

        #expect(throws: WorkingCopyError.savedByNewerVersion(3)) {
            try TestWorld(store: FileWorkingCopyStore(url: url))
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == newer)
        #expect(WorkingCopyError.savedByNewerVersion(3).localizedDescription
            == "This data was saved by a newer version of the app. Update the app to open it.")
    }

    /// A newer app may change the shape of nested items: here the Subject's required `name` is gone. The version must
    /// be read before the shape, or the refusal never comes.
    @Test func fileFromANewerVersionWithAnUnknownShapeIsRefused() throws {
        let newer = """
        {"version": 3, "subjects": [{"subject": {"id": "\(subjectID.uuidString)", "title": "Programming"}}]}
        """
        let url = try write(newer)

        #expect(throws: WorkingCopyError.savedByNewerVersion(3)) {
            try TestWorld(store: FileWorkingCopyStore(url: url))
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == newer)
    }
}
