import SwiftUI

/// The Subject's Students by Group, with search and the ways to add more. Editing and removing are done in the
/// spreadsheet.
struct StudentsView: View {
    let session: TeacherSession
    let subjectID: UUID
    @State private var query = ""
    @State private var isAddingStudent = false
    @State private var isImporting = false
    @State private var studentToRemove: Student?
    @State private var removalError: (any Error)?
    @Environment(\.openURL) private var openURL
    @Environment(AppRouter.self) private var router

    var body: some View {
        let students = session.searchStudents(subjectID: subjectID, query: query, group: nil, subgroup: nil)
        let sections = Self.sections(of: students, groupOrder: session.groups(subjectID: subjectID))
        let removed = session.removedStudents(subjectID: subjectID).filter {
            query.isEmpty || $0.fullName.localizedStandardContains(query)
        }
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
            if !removed.isEmpty {
                Section {
                    ForEach(removed) { student in
                        NavigationLink(value: Route.student(subjectID: subjectID, studentID: student.id)) {
                            Text(student.fullName.isEmpty ? String(localized: "Removed Student") : student.fullName)
                        }
                    }
                } header: {
                    Text("Removed from the spreadsheet")
                }
            }
            if !students.isEmpty {
                Section {
                } footer: {
                    Text("Rename Students or move them to another Group in the spreadsheet.")
                }
            }
        }
        .overlay {
            if students.isEmpty && removed.isEmpty {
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
            if session.spreadsheetURL(subjectID: subjectID) != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Open in Google Sheets", systemImage: "tablecells") {
                            if let url = session.spreadsheetURL(subjectID: subjectID) { openURL(url) }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .alert("Can't remove this Student", isPresented: Binding(get: { removalError != nil }, set: { if !$0 { removalError = nil } }), presenting: removalError) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(UserMessage.for(error).text)
        }
        .sheet(isPresented: $isAddingStudent) {
            AddStudentSheet(session: session, subjectID: subjectID)
        }
        .sheet(isPresented: $isImporting) {
            ImportStudentsSheet(session: session, subjectID: subjectID)
        }
    }

    private func row(for student: Student) -> some View {
        NavigationLink(value: Route.student(subjectID: subjectID, studentID: student.id)) {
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
        .contextMenu {
            Button("Open Student", systemImage: "person.crop.circle") {
                router.path.append(.student(subjectID: subjectID, studentID: student.id))
            }
            Button("Remove Student", systemImage: "person.crop.circle.badge.minus", role: .destructive) { studentToRemove = student }
                .disabled(session.pendingStudentIDs(subjectID: subjectID).contains(student.id))
        }
        // On the row, so the dialog points at the Student it names.
        .removeStudentConfirmation(of: $studentToRemove, for: student.id, session: session, subjectID: subjectID,
                                   onFailure: { removalError = $0 }, onRemoved: {})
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
