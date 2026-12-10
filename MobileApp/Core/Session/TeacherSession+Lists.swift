import Foundation

/// The teacher's changes to Students, Works and Prepared Questions made in the app. Each change is saved on
/// the phone and queued for the Subject Spreadsheet, then pushed if the spreadsheet can be reached.
extension TeacherSession {
    func addStudent(subjectID: UUID, fullName: String, group: String, subgroup: String?) async throws -> Student {
        let state = try connectedState(subjectID)
        let name = normalizedName(fullName)
        guard !name.isEmpty else { throw TeacherSessionError.emptyName }
        let group = normalizedName(group)
        guard !group.isEmpty else { throw TeacherSessionError.emptyGroup }
        let student = Student(id: UUID(), fullName: name, group: group, subgroup: normalizedSubgroup(subgroup))
        if let existing = state.students.first(where: {
            $0.group == student.group && $0.subgroup == student.subgroup && $0.fullName.caseInsensitiveCompare(name) == .orderedSame
        }) {
            return existing
        }
        commitAndPush(subjectID: subjectID, [.upsertStudent(student.id)]) { $0.students.append(student) }
        return student
    }

    /// Adds a Student for every line of `fullNames`, skipping blank lines and names already in the same
    /// Group and Subgroup (ignoring case). Returns only the Students added. A blank Group is refused.
    func importStudents(subjectID: UUID, fullNames: String, group: String, subgroup: String?) async throws -> [Student] {
        let state = try connectedState(subjectID)
        let group = normalizedName(group)
        guard !group.isEmpty else { throw TeacherSessionError.emptyGroup }
        let subgroup = normalizedSubgroup(subgroup)
        var names = state.students.filter { $0.group == group && $0.subgroup == subgroup }.map(\.fullName)
        var added: [Student] = []
        for line in fullNames.split(whereSeparator: \.isNewline) {
            let name = normalizedName(String(line))
            guard !name.isEmpty, !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            names.append(name)
            added.append(Student(id: UUID(), fullName: name, group: group, subgroup: subgroup))
        }
        guard !added.isEmpty else { return [] }
        commitAndPush(subjectID: subjectID, added.map { .upsertStudent($0.id) }) { $0.students += added }
        return added
    }

    /// A Subject has at most one Individual Work.
    func addWork(subjectID: UUID, name: String, kind: WorkKind) async throws -> Work {
        let state = try connectedState(subjectID)
        let name = normalizedName(name)
        guard !name.isEmpty else { throw TeacherSessionError.emptyName }
        if kind == .individual, state.works.contains(where: { $0.kind == .individual }) {
            throw TeacherSessionError.secondIndividualWork
        }
        let work = Work(id: UUID(), name: name, kind: kind)
        commitAndPush(subjectID: subjectID, [.upsertWork(work.id)]) { $0.works.append(work) }
        return work
    }

    func addPreparedQuestion(subjectID: UUID, workID: UUID, text: String) async throws -> PreparedQuestion {
        let state = try connectedState(subjectID)
        guard state.works.contains(where: { $0.id == workID }) else { throw TeacherSessionError.unknownWork }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TeacherSessionError.emptyQuestion }
        let question = PreparedQuestion(id: UUID(), workID: workID, text: text)
        commitAndPush(subjectID: subjectID, [.upsertQuestion(question.id)]) { $0.questions.append(question) }
        return question
    }

    func removePreparedQuestion(subjectID: UUID, questionID: UUID) async throws {
        let state = try connectedState(subjectID)
        guard state.questions.contains(where: { $0.id == questionID }) else { throw TeacherSessionError.unknownQuestion }
        commitAndPush(subjectID: subjectID, [.deleteQuestion(questionID)]) {
            $0.questions.removeAll { $0.id == questionID }
        }
    }

    /// Removes the Student from the list and queues the removal of their Students row and Group sheet row. Their
    /// Defenses stay on the phone and in the Journal; the phone keeps the Student's name while it holds any of them
    /// (`removedStudents(subjectID:)`). Refused while changes about the Student wait to reach the spreadsheet
    /// (`pendingStudentIDs(subjectID:)`): their Journal rows are written from the listed Student.
    func removeStudent(subjectID: UUID, studentID: UUID) async throws {
        let state = try connectedState(subjectID)
        guard state.students.contains(where: { $0.id == studentID }) else { throw TeacherSessionError.unknownStudent }
        guard !pendingStudentIDs(subjectID: subjectID).contains(studentID) else { throw TeacherSessionError.studentHasPendingChanges }
        commitAndPush(subjectID: subjectID, [.deleteStudent(studentID)]) { state in
            let listed = state.students
            state.students.removeAll { $0.id == studentID }
            state.keepRemovedStudents(formerlyListed: listed)
        }
    }

    // MARK: Helpers

    /// The spreadsheet is the master copy of the lists, so they are edited only while it is connected.
    private func connectedState(_ subjectID: UUID) throws -> SubjectState {
        let state = try subjectState(subjectID)
        guard state.subject.connection != nil else { throw TeacherSessionError.notConnected }
        return state
    }

    private func normalizedSubgroup(_ subgroup: String?) -> String? {
        guard let subgroup = subgroup.map(normalizedName), !subgroup.isEmpty else { return nil }
        return subgroup
    }
}
