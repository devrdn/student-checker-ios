import SwiftUI

/// One Work in a roster row: its name over the latest Defense's value, as its Group sheet cell shows it. A Grade sits in
/// a filled capsule, a share of answers or a score is plain, "—" means not defended yet, and a small "×2" counts the
/// attempts. Tapping it starts a new Defense of the Student on the Work. Content, not a floating control: no glass.
///
/// Every chip of a roster has the same width (`sharedWidth`, laid out by `WrappingRow`), so each Work stays in its own
/// column from row to row.
struct WorkChip: View {
    let mark: WorkMark
    let action: () -> Void
    @ScaledMetric(relativeTo: .body) private var minSide: CGFloat = 44

    /// The space on each side of the chip's text.
    static let horizontalPadding: CGFloat = 10

    init(mark: WorkMark, action: @escaping () -> Void) {
        self.mark = mark
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                // The name decides where the Defense goes: primary text, readable at arm's length. Regular weight, so
                // the bold value still leads.
                Text(mark.work.name)
                    .font(Self.nameFont)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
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
                .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: minSide, maxHeight: .infinity)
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
            // A Defense with neither questions nor a Grade puts nothing in the Group sheet: it only counts as defended.
            Image(systemName: "checkmark")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        case let value? where mark.isGrade:
            GradeBadge(grade: value)
        case let value?:
            Text(value)
                .font(Self.valueFont)
                .foregroundStyle(.primary)
        }
    }

    static let nameFont = Font.footnote
    /// The widest value a chip is laid out for ("10/10", or a Grade with "×2"); a wider one scales down.
    static let widestValue = "10/10"
    static let valueFont = Font.subheadline.weight(.semibold).monospacedDigit()

    /// The one width every chip of a roster takes: the widest name (or value) at the current text size and its
    /// padding, never below `minimum` (the touch target, and five chips a line on an iPhone at the default size) and
    /// never above `maximum` (a long name wraps or scales inside it instead of widening every chip).
    static func sharedWidth(widestContent: CGFloat, padding: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        min(max((widestContent + 2 * padding).rounded(.up), minimum), maximum)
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
