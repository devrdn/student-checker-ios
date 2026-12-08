import Foundation

/// Columns: ID, Full Name, Group, Subgroup.
enum StudentsSheet {
    static func decode(_ rows: [SheetRow], claims: inout IDClaims) -> [Student] {
        var students: [Student] = []
        for row in rows {
            let name = normalizedName(row.text(1))
            guard !name.isEmpty else { continue }
            let subgroup = normalizedName(row.text(3))
            students.append(Student(id: claims.claim(row), fullName: name, group: normalizedName(row.text(2)), subgroup: subgroup.isEmpty ? nil : subgroup))
        }
        return students
    }

    static func cells(_ student: Student) -> [CellContent] {
        [.id(student.id), .text(student.fullName), .text(student.group), student.subgroup.map(CellContent.text) ?? .empty]
    }
}

/// Columns: ID, Name, Kind.
enum WorksSheet {
    static func decode(_ rows: [SheetRow], claims: inout IDClaims) -> [Work] {
        var works: [Work] = []
        for row in rows {
            let name = normalizedName(row.text(1))
            guard !name.isEmpty else { continue }
            let kind: WorkKind = normalizedName(row.text(2)).caseInsensitiveCompare("individual") == .orderedSame ? .individual : .lab
            if kind == .individual, works.contains(where: { $0.kind == .individual }) { continue }
            works.append(Work(id: claims.claim(row), name: name, kind: kind))
        }
        return works
    }

    static func cells(_ work: Work) -> [CellContent] {
        [.id(work.id), .text(work.name), .text(work.kind.rawValue)]
    }
}

/// Columns: ID, Work ID, Text.
enum QuestionsSheet {
    static func decode(_ rows: [SheetRow], works: [Work], claims: inout IDClaims) -> [PreparedQuestion] {
        var questions: [PreparedQuestion] = []
        for row in rows {
            let text = row.text(2).trimmingCharacters(in: .whitespacesAndNewlines)
            let workCell = normalizedName(row.text(1))
            let work = UUID(sheetCell: workCell).flatMap { id in works.first { $0.id == id } }
                ?? works.first { $0.name.caseInsensitiveCompare(workCell) == .orderedSame }
            guard !text.isEmpty, let work else { continue }
            // The Work cell is written only when it does not hold the Work's ID (a retyped ID stays as typed).
            let rewriting: [CellContent]? = UUID(sheetCell: workCell) == work.id ? nil : [.id(work.id)]
            questions.append(PreparedQuestion(id: claims.claim(row, rewriting: rewriting), workID: work.id, text: text))
        }
        return questions
    }

    static func cells(_ question: PreparedQuestion) -> [CellContent] {
        [.id(question.id), .id(question.workID), .text(question.text)]
    }
}
