import Foundation

/// Rules for turning recorded Defenses into what the teacher sees: attempt numbers, answer summaries, Journal text.
enum DefenseRules {
    /// Attempt number of each Defense of one Student on one Work: 1, 2, … in the order recorded
    /// (by `recordedAt`, ties by position in `defenses`).
    static func attemptNumbers(of defenses: [Defense]) -> [UUID: Int] {
        let ordered = defenses.enumerated().sorted {
            ($0.element.recordedAt, $0.offset) < ($1.element.recordedAt, $1.offset)
        }
        var numbers: [UUID: Int] = [:]
        for (attempt, entry) in ordered.enumerated() {
            numbers[entry.element.id] = attempt + 1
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
