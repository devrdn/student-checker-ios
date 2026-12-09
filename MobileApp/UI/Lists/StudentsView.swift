import SwiftUI

/// The Subject's Students by Group, with search and the ways to add more. Editing and removing are done in the
/// spreadsheet.
struct StudentsView: View {
    let session: TeacherSession
    let subjectID: UUID
    @State private var query = ""
    @State private var isAddingStudent = false
    @State private var isImporting = false

    var body: some View {
        let students = session.searchStudents(subjectID: subjectID, query: query, group: nil, subgroup: nil)
        let sections = Self.sections(of: students, groupOrder: session.groups(subjectID: subjectID))
        List {
            ForEach(sections, id: \.group) { section in
                Section {
                    ForEach(section.students) { student in
                        row(for: student)
                    }
                } header: {
                    if section.group.isEmpty {
                        Text("No Group")
                    } else {
                        Text(section.group)
                    }
                }
            }
            if !students.isEmpty {
                Section {
                } footer: {
                    Text("Edit or remove Students in the spreadsheet.")
                }
            }
        }
        .overlay {
            if students.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No Students", systemImage: "person.2", description: Text("Add a Student or import a list."))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .navigationTitle("Students")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Student", systemImage: "person.badge.plus") { isAddingStudent = true }
                    Button("Import List", systemImage: "square.and.arrow.down") { isImporting = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .sheet(isPresented: $isAddingStudent) {
            AddStudentSheet(session: session, subjectID: subjectID)
        }
        .sheet(isPresented: $isImporting) {
            ImportStudentsSheet(session: session, subjectID: subjectID)
        }
    }

    private func row(for student: Student) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(student.fullName)
            if let subgroup = student.subgroup {
                Text(subgroup)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The Students split by Group in `groupOrder`, Students with a blank Group last. Inside a Group they are ordered
    /// by Subgroup, Students without one last, and keep the given order within a Subgroup.
    static func sections(of students: [Student], groupOrder: [String]) -> [(group: String, students: [Student])] {
        let named = groupOrder.filter { !$0.isEmpty } + [""]
        return named.compactMap { group in
            let inGroup = students.filter { $0.group == group }
            guard !inGroup.isEmpty else { return nil }
            let subgroups = Set(inGroup.compactMap(\.subgroup)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let ordered = (subgroups.map { Optional($0) } + [nil]).flatMap { subgroup in
                inGroup.filter { $0.subgroup == subgroup }
            }
            return (group, ordered)
        }
    }
}
