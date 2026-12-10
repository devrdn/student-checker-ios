import SwiftUI

/// The optional Defense Grade: "None" and ten round buttons 1–10 in a row that wraps; the chosen one is prominent,
/// so the system picks its label colour.
struct GradePicker: View {
    @Binding var grade: Int?
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 44
    /// The bordered button styles add their own padding around the label; the label is smaller by that much, so the
    /// drawn chip is `diameter` (at least 44 pt, the touch target), capped at `largestChipSide` at accessibility sizes.
    @ScaledMetric(relativeTo: .body) private var stylePadding: CGFloat = 14
    private var content: CGFloat {
        let side = min(diameter, largestChipSide)
        return side - stylePadding * side / diameter
    }

    var body: some View {
        WrappingRow(spacing: 8) {
            Button { grade = nil } label: {
                // As high as the number chips: at accessibility sizes the word shrinks rather than make the
                // capsule taller than `largestChipSide`.
                Text("None")
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 2)
                    .frame(minWidth: content)
                    .frame(height: content)
            }
            .chip(isChosen: grade == nil, shape: .capsule)
            .accessibilityLabel("No grade")
            .accessibilityAddTraits(grade == nil ? .isSelected : [])
            ForEach(1...10, id: \.self) { value in
                Button { grade = value } label: {
                    Text("\(value)")
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(width: content, height: content)
                }
                .chip(isChosen: grade == value, shape: .circle)
                .accessibilityLabel("Grade \(value)")
                .accessibilityAddTraits(grade == value ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    @Previewable @State var grade: Int? = 7
    Form { GradePicker(grade: $grade) }
}
