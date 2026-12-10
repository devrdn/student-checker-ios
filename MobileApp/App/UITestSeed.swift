#if DEBUG
import Foundation

/// A screen the UI tests (and the screenshots) open at launch: `-UITestOpen <rawValue>`.
enum UITestScreen: String {
    /// The roster of "Web development".
    case roster
    /// The roster of "Databases", a connected Subject with no Students and no Works (`UITestSeed.seedEmptySubject`).
    case emptySubject
    /// The screen of Petrov Ivan in "Web development" (Students list when he is removed: his stays reachable there).
    case student
    /// The Students list of "Web development".
    case students
    /// The screen of a Student of "Databases", which has no Works (`seedStudentWithoutWorks`).
    case studentNoWorks
    /// The screen of Petrov Ivan with the editor of a new Defense on Lab 2 open (`StudentView` presents it).
    case editor
    /// The same, with the editor's question bank open.
    case bank
    /// The prepared questions of Lab 1 in "Web development".
    case questions
}

/// The data the UI tests start from (launch argument `-UITestFakeGateway`, Debug builds only).
enum UITestSeed {
    /// One connected Subject "Web development" with Students Ivanova Anna (21-1, 21-1/1) and Petrov Ivan (21-1),
    /// Labs "Lab 1" and "Lab 2", and the Prepared Question "What does a PHP session store?" on both Labs. The rows are
    /// typed into the fake spreadsheet as the teacher would, then pulled.
    /// With `moreLabs` (launch argument `-UITestMoreLabs`, for screenshots of a fuller roster) the Works sheet also
    /// lists "Lab 3", "Lab 6", "Lab 7 REST" and "Lab 8".
    static func seed(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet, moreLabs: Bool = false) async throws {
        let subject = try session.createSubject(name: "Web development")
        try await session.connectToNewSpreadsheet(subjectID: subject.id)
        guard let connection = session.subjects.first(where: { $0.id == subject.id })?.connection else {
            throw TeacherSessionError.notConnected
        }
        let more: [(SheetKind, [String])] = moreLabs ? ["Lab 3", "Lab 6", "Lab 7 REST", "Lab 8"].map { (.works, ["", $0, "Lab"]) } : []
        let rows: [(SheetKind, [String])] = [
            (.students, ["", "Ivanova Anna", "21-1", "21-1/1"]),
            (.students, ["", "Petrov Ivan", "21-1"]),
            (.works, ["", "Lab 1", "Lab"]),
            (.works, ["", "Lab 2", "Lab"]),
        ] + more + [
            (.questions, ["", "Lab 1", "What does a PHP session store?"]),
            (.questions, ["", "Lab 2", "What does a PHP session store?"]),
        ]
        for (sheet, row) in rows {
            sheets.teacherAppendRow(row, sheet: connection.title(of: sheet), in: connection.spreadsheetID)
        }
        try await session.syncNow()
    }

    /// Launch argument `-UITestDefenses`, after `seed`: Ivanova Anna defends Lab 1 with grade 8; Petrov Ivan defends
    /// Lab 1 with one question answered and one half, then again with grade 6.
    static func seedDefenses(_ session: TeacherSession) async throws {
        let (subject, lab1) = try subjectAndLab1(session)
        let anna = try student("Ivanova Anna", in: subject, session)
        let ivan = try student("Petrov Ivan", in: subject, session)
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: anna.id, questions: [], grade: 8, note: "")
        let questions = [
            AskedQuestionInput(source: .typed("What does a PHP session store?"), result: .answered),
            AskedQuestionInput(source: .typed("What is a cookie?"), result: .half),
        ]
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: ivan.id, questions: questions, grade: nil, note: "")
        _ = try await session.recordDefense(subjectID: subject.id, workID: lab1.id, studentID: ivan.id, questions: [], grade: 6, note: "")
    }

    /// Launch argument `-UITestSkippedQuestions`, after `seed`: the teacher types a question of "Lab 9", which is no
    /// Work, and a "Lab 1" row without text into the Questions sheet (rows 4 and 5), and the app syncs.
    static func seedSkippedQuestions(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet) async throws {
        guard let connection = session.subjects.first(where: { $0.name == "Web development" })?.connection else {
            throw TeacherSessionError.notConnected
        }
        sheets.teacherAppendRow(["", "Lab 9", "What is REST?"], sheet: connection.title(of: .questions), in: connection.spreadsheetID)
        sheets.teacherAppendRow(["", "Lab 1", ""], sheet: connection.title(of: .questions), in: connection.spreadsheetID)
        try await session.syncNow()
    }

    /// For `UITestScreen.emptySubject`, after `seed` and before going offline (connecting needs the spreadsheet): a
    /// second Subject "Databases", connected, with nothing in its lists.
    static func seedEmptySubject(_ session: TeacherSession) async throws {
        let subject = try session.createSubject(name: "Databases")
        try await session.connectToNewSpreadsheet(subjectID: subject.id)
    }

    /// For `UITestScreen.studentNoWorks`, after `seedEmptySubject`: a Student in "Databases", which has no Works.
    static func seedStudentWithoutWorks(_ session: TeacherSession) async throws {
        guard let subject = session.subjects.first(where: { $0.name == "Databases" }) else { throw TeacherSessionError.unknownSubject }
        _ = try await session.addStudent(subjectID: subject.id, fullName: "Sidorov Petr", group: "21-1", subgroup: nil)
    }

    /// The navigation stack that shows `screen`.
    static func path(for screen: UITestScreen, session: TeacherSession) -> [Route] {
        let name = switch screen {
        case .roster: "Web development"
        case .emptySubject: "Databases"
        case .student, .students, .editor, .bank, .questions: "Web development"
        case .studentNoWorks: "Databases"
        }
        guard let subject = session.subjects.first(where: { $0.name == name }) else { return [] }
        switch screen {
        case .student, .editor, .bank:
            guard let petrov = (session.students(subjectID: subject.id) + session.removedStudents(subjectID: subject.id)).first(where: { $0.fullName == "Petrov Ivan" }) else { return [.subject(subject.id)] }
            return [.subject(subject.id), .student(subjectID: subject.id, studentID: petrov.id)]
        case .students:
            return [.subject(subject.id), .students(subject.id)]
        case .questions:
            guard let lab1 = session.works(subjectID: subject.id).first(where: { $0.name == "Lab 1" }) else { return [.subject(subject.id), .works(subject.id)] }
            return [.subject(subject.id), .works(subject.id), .questions(subjectID: subject.id, workID: lab1.id)]
        case .studentNoWorks:
            guard let student = session.students(subjectID: subject.id).first else { return [.subject(subject.id)] }
            return [.subject(subject.id), .student(subjectID: subject.id, studentID: student.id)]
        case .roster, .emptySubject:
            return [.subject(subject.id)]
        }
    }

    /// After `seed`: the teacher deletes Petrov Ivan's row in the spreadsheet and the app pulls, so the Defenses of
    /// his that the phone holds stay with their Student gone.
    static func removePetrovByHand(_ session: TeacherSession, sheets: InMemorySubjectSpreadsheet) async throws {
        guard let connection = session.subjects.first(where: { $0.name == "Web development" })?.connection else {
            throw TeacherSessionError.notConnected
        }
        await session.waitForPushes()
        // Students sheet: header, Ivanova Anna, Petrov Ivan.
        sheets.teacherDeleteRow(at: 2, sheet: connection.title(of: .students), in: connection.spreadsheetID)
        try await session.syncNow()
    }

    private static func subjectAndLab1(_ session: TeacherSession) throws -> (Subject, Work) {
        guard let subject = session.subjects.first(where: { $0.name == "Web development" }),
              let lab1 = session.works(subjectID: subject.id).first(where: { $0.name == "Lab 1" }) else {
            throw TeacherSessionError.unknownWork
        }
        return (subject, lab1)
    }

    private static func student(_ name: String, in subject: Subject, _ session: TeacherSession) throws -> Student {
        guard let student = session.students(subjectID: subject.id).first(where: { $0.fullName == name }) else {
            throw TeacherSessionError.unknownStudent
        }
        return student
    }
}
#endif
