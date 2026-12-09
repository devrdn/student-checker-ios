import SwiftUI

/// The Student section of the Defense editor: a search over the Subject's Students (the pair's Group or Subgroup
/// first), then the chosen Student with their earlier Defenses of the Work. A saved Defense keeps its Student.
struct StudentPicker: View {
    let session: TeacherSession
    let subjectID: UUID?
    let workID: UUID?
    /// The pair's Group and Subgroup, whose Students come first.
    let group: String?
    let subgroup: String?
    @Binding var studentID: UUID?
    /// The saved Defense being edited: its Student is fixed and it is not listed among the earlier ones.
    let editing: DefenseRecord?
    let focusSearch: Bool
    @State private var query = ""
    /// Change was tapped: the search field that replaces the chosen Student takes the focus.
    @State private var isChanging = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        if let studentID {
            chosen(studentID)
        } else {
            search
        }
    }

    // MARK: Search

    @ViewBuilder
    private var search: some View {
        let results = matches
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search Students", text: $query)
                .accessibilityIdentifier("studentSearch")
                .focused($isSearchFocused)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { pickOnlyMatch(of: results) }
        }
        .task {
            if focusSearch || isChanging { isSearchFocused = true }
        }
        if isSearchFocused || !query.isEmpty {
            ForEach(results) { student in
                Button { pick(student) } label: {
                    StudentLine(name: student.fullName, groups: groups(of: student))
                }
            }
            if results.isEmpty {
                Text("No Students match “\(query)”")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var matches: [Student] {
        guard let subjectID else { return [] }
        return session.searchStudents(subjectID: subjectID, query: query, group: group, subgroup: subgroup)
    }

    private func pick(_ student: Student) {
        studentID = student.id
        query = ""
        isSearchFocused = false
    }

    /// Return picks the Student when the query leaves only one.
    private func pickOnlyMatch(of results: [Student]) {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, results.count == 1 else { return }
        pick(results[0])
    }

    // MARK: Chosen Student

    @ViewBuilder
    private func chosen(_ id: UUID) -> some View {
        let student = subjectID.flatMap { subjectID in session.students(subjectID: subjectID).first { $0.id == id } }
        HStack {
            StudentLine(name: student?.fullName ?? editing?.studentName ?? "", groups: student.map(groups(of:)))
            Spacer()
            if editing == nil {
                Button("Change") {
                    isChanging = true
                    studentID = nil
                }
                .buttonStyle(.borderless)
            }
        }
        ForEach(earlierDefenses(of: id)) { defense in
            Label {
                if defense.value.isEmpty {
                    Text("Attempt \(defense.attempt) · \(defense.date)")
                } else {
                    Text("Attempt \(defense.attempt) · \(defense.date) · \(defense.value)")
                }
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private func earlierDefenses(of studentID: UUID) -> [DefenseRecord] {
        guard let subjectID, let workID else { return [] }
        return session.previousDefenses(subjectID: subjectID, studentID: studentID, workID: workID).filter { $0.id != editing?.id }
    }

    private func groups(of student: Student) -> String {
        guard let subgroup = student.subgroup else { return student.group }
        return "\(student.group) · \(subgroup)"
    }
}

/// A Student's name over their Group and Subgroup.
private struct StudentLine: View {
    let name: String
    let groups: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Explicit colours: inside a button the hierarchical styles would take the tint.
            Text(name)
                .foregroundStyle(Color.primary)
            if let groups {
                Text(groups)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
