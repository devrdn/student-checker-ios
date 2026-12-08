import SwiftUI

/// The optional Defense Grade: "None" and ten round buttons 1–10 in a row that wraps; the chosen one is filled
/// with the accent colour.
struct GradePicker: View {
    @Binding var grade: Int?
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 44

    var body: some View {
        WrappingRow(spacing: 8) {
            Button { grade = nil } label: {
                Text("None")
                    .padding(.horizontal, 14)
                    .frame(minWidth: 44, minHeight: diameter)
                    .foregroundStyle(grade == nil ? Color.white : Color.primary)
                    .background(grade == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                    .contentShape(.capsule)
            }
            .accessibilityLabel("No grade")
            .accessibilityAddTraits(grade == nil ? .isSelected : [])
            ForEach(1...10, id: \.self) { value in
                Button { grade = value } label: {
                    Text("\(value)")
                        .monospacedDigit()
                        .frame(width: diameter, height: diameter)
                        .foregroundStyle(grade == value ? Color.white : Color.primary)
                        .background(grade == value ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: .circle)
                        .contentShape(.circle)
                }
                .accessibilityLabel("Grade \(value)")
                .accessibilityAddTraits(grade == value ? .isSelected : [])
            }
        }
        // Several buttons share one form row: each must take only its own taps.
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }
}

/// Lays its views out left to right, starting a new line when the next one does not fit.
private struct WrappingRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

#Preview {
    @Previewable @State var grade: Int? = 7
    Form { GradePicker(grade: $grade) }
}
