#if DEBUG
import Foundation

/// The data the UI tests start from (launch argument `-UITestFakeGateway`, Debug builds only).
enum UITestSeed {
    /// One connected Subject "Web development" with Students Ivanova Anna (21-1, 21-1/1) and Petrov Ivan (21-1),
    /// Labs "Lab 1" and "Lab 2", and one Prepared Question on Lab 1. The rows are typed into the fake spreadsheet as
    /// the teacher would, then pulled.
    static func seed(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet) async throws {
        let subject = try session.createSubject(name: "Web development")
        try await session.connectToNewSpreadsheet(subjectID: subject.id)
        guard let spreadsheet = session.subjects.first(where: { $0.id == subject.id })?.connection?.spreadsheetID else {
            throw TeacherSessionError.notConnected
        }
        let rows: [(SheetKind, [String])] = [
            (.students, ["", "Ivanova Anna", "21-1", "21-1/1"]),
            (.students, ["", "Petrov Ivan", "21-1"]),
            (.works, ["", "Lab 1", "Lab"]),
            (.works, ["", "Lab 2", "Lab"]),
            (.questions, ["", "Lab 1", "What does a PHP session store?"]),
        ]
        for (sheet, row) in rows {
            sheets.teacherAppendRow(row, sheet: sheet.rawValue, in: spreadsheet)
        }
        try await session.syncNow()
    }

    /// Launch argument `-UITestPairWithDefenses`, after `seed`: starts a pair for "Web development", Group 21-1, all
    /// Subgroups, Lab 1 and records two Defenses (Ivanova Anna with grade 8, Petrov Ivan with answers and no grade).
    /// The route to open on.
    static func seedPair(_ session: TeacherSession) async throws -> [Route] {
        guard let subject = session.subjects.first(where: { $0.name == "Web development" }),
              let lab = session.works(subjectID: subject.id).first(where: { $0.name == "Lab 1" }),
              let anna = session.students(subjectID: subject.id).first(where: { $0.fullName == "Ivanova Anna" }),
              let ivan = session.students(subjectID: subject.id).first(where: { $0.fullName == "Petrov Ivan" }) else {
            throw TeacherSessionError.unknownSubject
        }
        try session.startPair(subjectID: subject.id, group: "21-1", subgroup: nil, workID: lab.id)
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab.id, studentID: anna.id, questions: [], grade: 8, note: "")
        let questions = [
            AskedQuestionInput(source: .typed("What does a PHP session store?"), result: .answered),
            AskedQuestionInput(source: .typed("What is a cookie?"), result: .half),
        ]
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab.id, studentID: ivan.id, questions: questions, grade: nil, note: "")
        return [.subject(subject.id), .pair]
    }

    /// Launch argument `-UITestRemovedStudentDefense`, after `seedPair`: the teacher deletes Petrov Ivan's row in the
    /// spreadsheet and the app pulls, so his Defense stays in the pair with its Student gone.
    static func removePetrov(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet) async throws {
        guard let spreadsheet = session.subjects.first(where: { $0.name == "Web development" })?.connection?.spreadsheetID else {
            throw TeacherSessionError.notConnected
        }
        await session.waitForPushes()
        // Students sheet: header, Ivanova Anna, Petrov Ivan.
        sheets.teacherDeleteRow(at: 2, sheet: SheetKind.students.rawValue, in: spreadsheet)
        try await session.syncNow()
    }

    /// Launch argument `-UITestEndPairLater`, after `seedPair`: after `delay` seconds (12 by default: time to open the editor) the teacher deletes Lab 1 in the
    /// spreadsheet and the app pulls, which ends the pair (a UI test opens the Defense editor in the meantime).
    static func endPairLater(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet, delay: Double = 12) async throws {
        guard let spreadsheet = session.subjects.first(where: { $0.name == "Web development" })?.connection?.spreadsheetID else {
            throw TeacherSessionError.notConnected
        }
        await session.waitForPushes()
        try await Task.sleep(for: .seconds(delay))
        // Works sheet: header, Lab 1, Lab 2.
        sheets.teacherDeleteRow(at: 1, sheet: SheetKind.works.rawValue, in: spreadsheet)
        try await session.syncNow()
    }
}
#endif
