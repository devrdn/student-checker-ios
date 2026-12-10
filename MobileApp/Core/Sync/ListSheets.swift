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

/// A row of the Questions sheet the app could not use, and why.
nonisolated struct SkippedQuestionRow: Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        /// The Text column is blank.
        case noText
        /// The Work column is blank.
        case noWork
        /// The Work column names no Work; holds the name as typed, with extra spaces removed.
        case unknownWork(String)
        /// The Work column holds the ID of a Work no longer in the Works sheet.
        case removedWork
    }

    /// 1-based, as Google Sheets numbers rows.
    let rowNumber: Int
    let reason: Reason
}

/// Columns: ID, Work, Text. The Work column holds the Work's ID; a teacher may type the Work's name instead, which
/// matches ignoring case and extra spaces and is replaced by the ID.
enum QuestionsSheet {
    /// The questions in sheet order, and the rows that hold something but cannot be used, in sheet order. A row whose
    /// Work and Text are both blank (a question cleared by hand) is skipped without being reported.
    static func decode(_ rows: [SheetRow], works: [Work], claims: inout IDClaims) -> (questions: [PreparedQuestion], skipped: [SkippedQuestionRow]) {
        var questions: [PreparedQuestion] = []
        var skipped: [SkippedQuestionRow] = []
        for row in rows {
            let text = row.text(2).trimmingCharacters(in: .whitespacesAndNewlines)
            let workCell = normalizedName(row.text(1))
            func skip(_ reason: SkippedQuestionRow.Reason) {
                skipped.append(SkippedQuestionRow(rowNumber: row.row + 1, reason: reason))
            }
            if workCell.isEmpty, text.isEmpty { continue }
            if text.isEmpty { skip(.noText); continue }
            if workCell.isEmpty { skip(.noWork); continue }
            let typedID = UUID(sheetCell: workCell)
            let work: Work
            if let typedID {
                guard let found = works.first(where: { $0.id == typedID }) else { skip(.removedWork); continue }
                work = found
            } else {
                guard let found = works.first(where: { $0.name.caseInsensitiveCompare(workCell) == .orderedSame }) else {
                    skip(.unknownWork(workCell)); continue
                }
                work = found
            }
            // The Work cell is written only when it does not hold the Work's ID (a retyped ID stays as typed).
            let rewriting: [CellContent]? = typedID == work.id ? nil : [.id(work.id)]
            questions.append(PreparedQuestion(id: claims.claim(row, rewriting: rewriting), workID: work.id, text: text))
        }
        return (questions, skipped)
    }

    static func cells(_ question: PreparedQuestion) -> [CellContent] {
        [.id(question.id), .id(question.workID), .text(question.text)]
    }
}
