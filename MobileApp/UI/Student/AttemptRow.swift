import SwiftUI

/// One saved Defense in a list: "Attempt 2" and its date, the value (a Grade in a badge, a share of answers plain),
/// and the first line of the note beneath. Content, not a control: no glass. It reads as one element.
struct AttemptRow: View {
    let record: DefenseRecord
    let timeZone: TimeZone

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // At the largest sizes the value drops under the date instead of squeezing the words.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    value
                }
                VStack(alignment: .leading, spacing: 4) {
                    title
                    value
                }
            }
            if let line = firstNoteLine {
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.accessibilityText(for: record)))
        .accessibilityValue(firstNoteLine.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Attempt \(record.attempt)")
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(dateText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder
    private var value: some View {
        if record.grade != nil {
            GradeBadge(grade: record.value)
        } else if record.value.isEmpty {
            Image(systemName: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        } else {
            Text(record.value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    private var firstNoteLine: String? {
        record.note.split(whereSeparator: \.isNewline).first
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private var dateText: String { Self.dateText(of: record, timeZone: timeZone) }

    /// The Defense's day as the teacher's calendar writes it; the stored "YYYY-MM-DD" when it does not parse.
    static func dateText(of record: DefenseRecord, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = record.date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else {
            return record.date
        }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: timeZone))
    }

    /// The title of the confirmation before an attempt is deleted: "Delete Attempt 3 of Lab 1?".
    static func deleteTitle(attempt: Int, workName: String) -> String {
        String(localized: "Delete Attempt \(attempt) of \(workName)?")
    }

    /// What VoiceOver reads (and the row's label): "Attempt 2, 2026-09-15, 1.5 of 2 answered", "…, grade 8".
    static func accessibilityText(for record: DefenseRecord) -> String {
        let attempt = record.attempt, date = record.date, value = record.value
        if record.grade != nil { return String(localized: "Attempt \(attempt), \(date), grade \(value)") }
        if value.isEmpty { return String(localized: "Attempt \(attempt), \(date), defended") }
        let parts = value.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2 { return String(localized: "Attempt \(attempt), \(date), \(parts[0]) of \(parts[1]) answered") }
        return String(localized: "Attempt \(attempt), \(date), score \(value)")
    }
}
