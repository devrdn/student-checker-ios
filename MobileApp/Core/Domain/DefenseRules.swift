import Foundation

/// Rules for turning recorded Defenses into what the teacher sees: attempt numbers, answer summaries, Journal text
/// and Group sheet cells.
enum DefenseRules {
    /// In the order recorded: by `recordedAt`, ties by position in `defenses` (the order they were saved).
    static func orderedByRecording(_ defenses: [Defense]) -> [Defense] {
        defenses.enumerated()
            .sorted { ($0.element.recordedAt, $0.offset) < ($1.element.recordedAt, $1.offset) }
            .map(\.element)
    }

    /// Attempt number of each Defense of one Student on one Work: 1, 2, … in the order recorded.
    static func attemptNumbers(of defenses: [Defense]) -> [UUID: Int] {
        var numbers: [UUID: Int] = [:]
        for (attempt, defense) in orderedByRecording(defenses).enumerated() {
            numbers[defense.id] = attempt + 1
        }
        return numbers
    }

    static func resultText(_ result: AnswerResult) -> String {
        switch result {
        case .answered: "answered"
        case .half: "half"
        case .notAnswered: "not answered"
        case .score(let score): String(score)
        }
    }

    /// With any score: the average of the questions (answered counts 10, half 5, not answered 1), rounded to a
    /// whole number. Otherwise "<answered>/<asked>", a half answer counting 0.5.
    static func answeredSummary(of questions: [AskedQuestion]) -> CellContent {
        let hasScore = questions.contains { if case .score = $0.result { true } else { false } }
        if hasScore {
            let points = questions.map { question -> Int in
                switch question.result {
                case .answered: 10
                case .half: 5
                case .notAnswered: 1
                case .score(let score): score
                }
            }
            let average = Double(points.reduce(0, +)) / Double(points.count)
            return .number(average.rounded(.toNearestOrAwayFromZero))
        }
        let halves = questions.reduce(0) { total, question in
            switch question.result {
            case .answered: total + 2
            case .half: total + 1
            default: total
            }
        }
        let answered = halves % 2 == 0 ? String(halves / 2) : "\(halves / 2).5"
        return .text("\(answered)/\(questions.count)")
    }

    /// The question lines of the Journal and the Group sheet cell note: "<text> — <result>".
    static func questionLines(_ questions: [AskedQuestion]) -> [String] {
        questions.map { "\($0.text) — \(resultText($0.result))" }
    }

    // MARK: Group sheet cells

    /// A Student's Work cell: the latest Defense's Grade, or else its answered summary; empty with no Defense.
    static func summaryValue(latest: Defense?) -> CellContent {
        guard let latest else { return .empty }
        if let grade = latest.grade { return .number(Double(grade)) }
        return answeredSummary(of: latest.askedQuestions)
    }

    /// One block per Defense, newest first, joined by a line of ten hyphens; nil when there is no Defense.
    static func summaryNote(_ defenses: [Defense], attempts: [UUID: Int], timeZone: TimeZone) -> String? {
        guard !defenses.isEmpty else { return nil }
        let blocks = orderedByRecording(defenses).reversed().map { defense in
            var lines = ["Date: \(day(defense.recordedAt, in: timeZone))", "Attempt: \(attempts[defense.id] ?? 1)", gradeLine(defense)]
            let questions = questionLines(defense.askedQuestions)
            if !questions.isEmpty { lines += ["Questions:"] + questions.map { "• \($0)" } }
            let comments = noteLines(defense.note)
            if !comments.isEmpty { lines += ["Comments:"] + comments.map { "• \($0)" } }
            return lines.joined(separator: "\n")
        }
        return blocks.joined(separator: "\n----------\n")
    }

    /// "Grade: 7"; without a Grade, "Answered: 1.5/3" or "Average: 8".
    private static func gradeLine(_ defense: Defense) -> String {
        if let grade = defense.grade { return "Grade: \(grade)" }
        switch answeredSummary(of: defense.askedQuestions) {
        case .number(let average): return "Average: \(Int(average))"
        case .text(let answered): return "Answered: \(answered)"
        case .empty, .formula: preconditionFailure("answeredSummary gives a number or text")
        }
    }

    // MARK: Text

    /// The non-empty lines of a note, each trimmed.
    static func noteLines(_ note: String) -> [String] {
        note.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// "YYYY-MM-DD" of the calendar day `date` falls on in `timeZone`.
    static func day(_ date: Date, in timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }
}
