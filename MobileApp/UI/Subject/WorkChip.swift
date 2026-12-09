import SwiftUI

/// One Work in a roster row: its name over the latest Defense's value, as the Summary cell shows it. A Grade sits in
/// a filled capsule, a share of answers or a score is plain, "—" means not defended yet, and a small "×2" counts the
/// attempts. Tapping it starts a new Defense of the Student on the Work. Content, not a floating control: no glass.
struct WorkChip: View {
    let mark: WorkMark
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var minSide: CGFloat = 44

    init(mark: WorkMark, action: @escaping () -> Void) {
        self.mark = mark
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(mark.work.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 3) {
                    value
                    if mark.attempts > 1 {
                        Text(verbatim: "×\(mark.attempts)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                // The value is what the chip is for: it keeps its full width; the name scales down first.
                .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: minSide, minHeight: minSide)
            .background(.fill.tertiary, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel(Text(verbatim: Self.accessibilityText(for: mark)))
        .accessibilityHint("Records a new Defense")
        .accessibilityIdentifier("chip")
    }

    @ViewBuilder
    private var value: some View {
        switch mark.value {
        case nil:
            Text(verbatim: "—")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        case "":
            // A Defense with neither questions nor a Grade puts nothing in the Summary: it only counts as defended.
            Image(systemName: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        case let value? where mark.isGrade:
            GradeBadge(grade: value)
        case let value?:
            Text(value)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    /// What VoiceOver reads: the Work, what the value means, and the latest attempt's number.
    static func accessibilityText(for mark: WorkMark) -> String {
        let name = mark.work.name
        guard let value = mark.value else { return String(localized: "\(name), not defended") }
        let attempt = mark.attempts
        if mark.isGrade { return String(localized: "\(name), grade \(value), attempt \(attempt)") }
        if value.isEmpty { return String(localized: "\(name), defended, attempt \(attempt)") }
        let parts = value.split(separator: "/", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            return String(localized: "\(name), \(parts[0]) of \(parts[1]) answered, attempt \(attempt)")
        }
        return String(localized: "\(name), score \(value), attempt \(attempt)")
    }
}

/// Dims a button of a roster row (a chip, the name) while it is pressed. An explicit style, so each button in a list
/// row takes only its own taps instead of the whole row's.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// A Defense Grade in a filled capsule, so it reads as a grade next to a plain `answered/asked` share. Content: no glass.
struct GradeBadge: View {
    let grade: String

    var body: some View {
        Text(grade)
            .font(.subheadline.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .background(Color.accentColor, in: .capsule)
    }
}
