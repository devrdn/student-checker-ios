import Foundation

/// The four service sheets the app keeps per Subject; the Students' rows and Work cells are on the Group sheets
/// (`GroupSheetLayout`).
enum SheetKind: String, CaseIterable, Codable, Sendable {
    case students = "Students"
    case works = "Works"
    case questions = "Questions"
    case journal = "Journal"

    /// Rows written when the sheet is created.
    var headerRows: [[String]] {
        switch self {
        case .students: [["ID", "Full Name", "Group", "Subgroup"]]
        case .works: [["ID", "Name", "Kind"]]
        case .questions: [["ID", "Work", "Text"]]
        case .journal: [["Defense ID", "Date", "Student ID", "Student", "Group", "Subgroup",
                         "Work", "Attempt", "Grade", "Answered", "Questions", "Comments"]]
        }
    }

    var hiddenRows: Set<Int> { [] }

    var hiddenColumns: Set<Int> {
        self == .journal ? [0, 2] : [0]
    }

    /// Columns of plain text: the Group and Subgroup columns, where a teacher types "21-1".
    var textColumns: Set<Int> {
        switch self {
        case .students: [2, 3]
        case .journal: [4, 5]
        case .works, .questions: []
        }
    }
}

extension SheetKind {
    /// The sheet as created, titled as `SpreadsheetConnection.title(of:prefix:style:)` gives it; hidden in the
    /// `.joined` style.
    func newSheet(prefix: String?, style: SheetTitleStyle) -> NewSheet {
        NewSheet(title: SpreadsheetConnection.title(of: self, prefix: prefix, style: style), rows: headerRows,
                 hiddenRows: hiddenRows, hiddenColumns: hiddenColumns, textColumns: textColumns, isHidden: style == .joined)
    }
}

/// A Group sheet: one per Group of a Subject, holding that Group's Students and their Work cells (`GroupSheets`).
/// Work IDs and `LAB_TOTAL` in the hidden row 1, Student IDs in the hidden column A.
nonisolated enum GroupSheetLayout {
    /// What a title says in place of a blank Group.
    static let noGroupName = "No Group"
    static let headerRows: [[String]] = [["ID", "", SummaryLayout.labTotalMarker], ["", "Full Name", SummaryLayout.labTotalHeader]]

    /// "<subject>-<group>"; a blank group is "<subject>-No Group".
    static func title(subject: String, group: String) -> String {
        let group = group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? noGroupName : group
        return "\(subject)-\(group)"
    }

    /// `headerRows`, the ID row and column hidden, no text columns.
    static func newSheet(title: String) -> NewSheet {
        NewSheet(title: title, rows: headerRows, hiddenRows: [0], hiddenColumns: [0])
    }
}
