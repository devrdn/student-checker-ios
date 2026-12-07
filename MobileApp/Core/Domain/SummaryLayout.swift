import Foundation

/// One structural change to a list of IDs (Summary columns or rows), with array semantics.
enum LayoutStep: Equatable {
    case delete(at: Int)
    case insert(id: String, at: Int)
    /// Remove at `from`, insert at `to` (final position).
    case move(from: Int, to: Int)

    /// Applies the step to `items`, making an inserted element from its ID with `make`.
    func apply<Element>(to items: inout [Element], inserting make: (String) -> Element) {
        switch self {
        case .delete(let index): items.remove(at: index)
        case .insert(let id, let index): items.insert(make(id), at: index)
        case .move(let from, let to): items.insert(items.remove(at: from), at: to)
        }
    }
}

/// Where the app's block sits in the Summary and how it changes. The block's columns run from D to the last
/// column with an app marker (a Work ID or LAB_TOTAL) in the hidden row 1; its rows run from row 3 to the last row
/// with a Student ID in column A. Other columns and rows, inside the block or after it, are the teacher's.
enum SummaryLayout {
    static let labTotalMarker = "LAB_TOTAL"
    static let labTotalHeader = "Lab Total"
    /// 0-based: column D.
    static let firstWorkColumn = 3
    /// 0-based: row 3.
    static let firstStudentRow = 2

    /// The steps that turn `current` into `target`; indices are relative to the block and to the list as it
    /// stands when the step runs. Deletes come first (highest index down), then each target position is filled
    /// by moving the ID up from further down, or by inserting it.
    static func steps(current: [String], target: [String]) -> [LayoutStep] {
        var current = current
        var steps: [LayoutStep] = []
        func run(_ step: LayoutStep) {
            steps.append(step)
            step.apply(to: &current) { $0 }
        }

        let wanted = Set(target)
        for index in current.indices.reversed() where !wanted.contains(current[index]) {
            run(.delete(at: index))
        }
        for (index, id) in target.enumerated() {
            if index < current.count, current[index] == id { continue }
            if let found = current.indices.dropFirst(index + 1).first(where: { current[$0] == id }) {
                run(.move(from: found, to: index))
            } else {
                run(.insert(id: id, at: index))
            }
        }
        return steps
    }

    /// A Student's Work cell in the Summary's `rows` (as read), found by the hidden IDs: the first row from row 3
    /// whose column A holds the Student's ID and the first column from D whose row-1 marker is the Work's ID.
    /// Nil when either is missing.
    static func cell(studentID: UUID, workID: UUID, in rows: [[String]]) -> (row: Int, column: Int)? {
        let studentMarker = studentID.uuidString, workMarker = workID.uuidString
        guard let markers = rows.first,
              let row = rows.indices.dropFirst(firstStudentRow).first(where: { rows[$0].first == studentMarker }),
              let column = markers.indices.dropFirst(firstWorkColumn).first(where: { markers[$0] == workMarker }) else { return nil }
        return (row, column)
    }

    /// 0 → "A", 25 → "Z", 26 → "AA".
    static func columnLetter(_ index: Int) -> String {
        var number = index + 1
        var letters = ""
        while number > 0 {
            let remainder = (number - 1) % 26
            letters = String(UnicodeScalar(UInt8(65 + remainder))) + letters
            number = (number - 1) / 26
        }
        return letters
    }

    /// The average of `labCount` Lab columns starting at D in `row` (0-based), blank when there is nothing to average.
    static func labTotalFormula(row: Int, labCount: Int) -> String {
        labTotalFormula(row: row, labColumns: labCount > 0 ? firstWorkColumn...(firstWorkColumn + labCount - 1) : nil)
    }

    /// The average of the columns from the first to the last Lab column in `row` (0-based); a teacher's column in
    /// between does no harm, since AVERAGE skips text and blanks. `nil` when there are no Labs.
    static func labTotalFormula(row: Int, labColumns: ClosedRange<Int>?) -> String {
        guard let labColumns else { return "=IFERROR(AVERAGE(\"\"),\"\")" }
        let first = columnLetter(labColumns.lowerBound), last = columnLetter(labColumns.upperBound)
        return "=IFERROR(AVERAGE(\(first)\(row + 1):\(last)\(row + 1)),\"\")"
    }

    /// True for any formula of the app's Lab Total shape; anything else in a Lab Total cell is the teacher's.
    static func isAppLabTotalFormula(_ formula: String) -> Bool {
        formula.hasPrefix("=IFERROR(AVERAGE(") && formula.hasSuffix("),\"\")")
    }
}
