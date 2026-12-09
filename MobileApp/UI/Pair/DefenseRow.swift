import SwiftUI

/// One recorded Defense in the pair's list: who, which attempt and when, and what it put in the Summary. A Defense
/// whose Student a pull removed reads "Removed Student".
struct DefenseRow: View {
    let defense: DefenseRecord
    /// The teacher's time zone, the one the Journal's dates use.
    let timeZone: TimeZone
    @ScaledMetric(relativeTo: .subheadline) private var circle: CGFloat = 40

    var body: some View {
        HStack(spacing: 12) {
            Text(initials)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: circle, height: circle)
                .background(.tint.opacity(0.15), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if defense.isStudentListed {
                    Text(defense.studentName)
                } else {
                    Text("Removed Student")
                        .foregroundStyle(.secondary)
                }
                Text("Attempt \(defense.attempt) · \(time)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(defense.value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private var time: String {
        defense.recordedAt.formatted(Date.FormatStyle(time: .shortened, timeZone: timeZone))
    }

    /// The first letters of the first two words of the name; "?" for a removed Student.
    private var initials: String {
        guard defense.isStudentListed else { return "?" }
        return defense.studentName.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined()
    }
}
