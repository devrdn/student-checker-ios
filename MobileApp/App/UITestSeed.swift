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
}
#endif
