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

    /// `headerRows`, the ID row and column hidden, no text columns, styled (`GroupSheetStyle`), the ID and Full Name
    /// columns frozen. Its rows are not frozen yet: with the ID row hidden, freezing both would freeze every visible
    /// row, which Sheets refuses. The first Student row brings `.freezeRows` (`GroupSheets`).
    static func newSheet(title: String) -> NewSheet {
        NewSheet(title: title, rows: headerRows, hiddenRows: [0], hiddenColumns: [0], isStyled: true,
                 frozenColumns: GroupSheetStyle.frozenColumns)
    }
}

/// The look of a Group sheet, sampled from the teacher's own journal (`docs/superpowers/references/teacher-sheet-style.webp`):
/// the header row filled dark green with white bold text and filter arrows, Roboto Mono on the whole sheet, thin grey
/// borders, white and light-grey rows, and the hidden ID row, the header row, the hidden ID column and the Full Name
/// column frozen. Colours are "#RRGGBB"; rows and columns are 0-based.
///
/// The banding (its header colour is `headerFill` too), the filter and the frozen columns are set once, when the app
/// creates the sheet. The `frozenRows` are frozen while the sheet has a row below them, since Sheets refuses to
/// freeze every visible row: from its first Student row on, and unfrozen before its last row below the header goes
/// (`GroupSheets`). Banding and filter run from the header row, open to the right and downwards, so
/// rows and columns added later are inside them. The cell formats (font, header fill and text, borders) are set then
/// too, and again by `SheetChange.restyle` when a layout inserts rows or columns, since an inserted row or column
/// starts plain; the header row's own fill keeps its white text readable on a sheet that lacks the banding. A cell's
/// own background below the header, such as a teacher's colour or the white of a changed Work cell, shows over the
/// banding.
nonisolated enum GroupSheetStyle {
    static let headerFill = "#356854", headerText = "#FFFFFF", bandColors = ["#FFFFFF", "#F6F8FA"]
    static let borderColor = "#B7B7B7", fontFamily = "Roboto Mono"
    static let headerRow = 1, frozenRows = 2, frozenColumns = 2
}
