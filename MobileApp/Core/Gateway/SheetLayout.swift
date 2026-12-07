import Foundation

/// The five sheets the app keeps per Subject.
enum SheetKind: String, CaseIterable, Codable, Sendable {
    case students = "Students"
    case works = "Works"
    case questions = "Questions"
    case journal = "Journal"
    case summary = "Summary"

    static let labTotalMarker = "LAB_TOTAL"

    /// Rows written when the sheet is created.
    var headerRows: [[String]] {
        switch self {
        case .students: [["ID", "Full Name", "Group", "Subgroup"]]
        case .works: [["ID", "Name", "Kind"]]
        case .questions: [["ID", "Work ID", "Text"]]
        case .journal: [["Defense ID", "Date", "Student ID", "Student", "Group", "Subgroup",
                         "Work", "Attempt", "Grade", "Answered", "Questions", "Comments"]]
        case .summary: [["ID", "", "", Self.labTotalMarker], ["", "Full Name", "Group", "Lab Total"]]
        }
    }

    var hiddenRows: Set<Int> {
        self == .summary ? [0] : []
    }

    var hiddenColumns: Set<Int> {
        self == .journal ? [0, 2] : [0]
    }
}
