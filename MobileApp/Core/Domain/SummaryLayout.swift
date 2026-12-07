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

/// Where the app's block sits in the Summary and how it changes. The block's columns start at D and run until
/// the first blank marker in the hidden row 1; its rows start at row 3 and run until the first blank ID in column A.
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

    /// The average of the Lab columns (which start at D) in `row` (0-based), blank when there is nothing to average.
    static func labTotalFormula(row: Int, labCount: Int) -> String {
        guard labCount > 0 else { return "=IFERROR(AVERAGE(\"\"),\"\")" }
        let first = columnLetter(firstWorkColumn), last = columnLetter(firstWorkColumn + labCount - 1)
        return "=IFERROR(AVERAGE(\(first)\(row + 1):\(last)\(row + 1)),\"\")"
    }

    /// True for any formula of the app's Lab Total shape; anything else in a Lab Total cell is the teacher's.
    static func isAppLabTotalFormula(_ formula: String) -> Bool {
        formula.hasPrefix("=IFERROR(AVERAGE(") && formula.hasSuffix("),\"\")")
    }
}
