import SwiftUI

/// One recorded Defense in the pair's list: who, which attempt and when, and what it put in the Summary.
struct DefenseRow: View {
    let defense: DefenseRecord

    var body: some View {
        HStack(spacing: 12) {
            Text(initials)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.tint)
                .frame(width: 40, height: 40)
                .background(.tint.opacity(0.15), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(defense.studentName)
                Text("Attempt \(defense.attempt) · \(defense.recordedAt.formatted(date: .omitted, time: .shortened))")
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

    /// The first letters of the first two words of the name.
    private var initials: String {
        defense.studentName.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined()
    }
}
