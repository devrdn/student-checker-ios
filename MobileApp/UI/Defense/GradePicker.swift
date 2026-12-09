import SwiftUI

/// The optional Defense Grade: "None" and ten round buttons 1–10 in a row that wraps; the chosen one is prominent,
/// so the system picks its label colour.
struct GradePicker: View {
    @Binding var grade: Int?
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 44
    /// The bordered button styles add their own padding around the label; the label is smaller by that much, so the
    /// drawn chip is `diameter` (at least 44 pt, the touch target).
    private let stylePadding: CGFloat = 14
    private var content: CGFloat { diameter - stylePadding }

    var body: some View {
        WrappingRow(spacing: 8) {
            Button { grade = nil } label: {
                Text("None")
                    .padding(.horizontal, 2)
                    .frame(minWidth: content, minHeight: content)
            }
            .chip(isChosen: grade == nil, shape: .capsule)
            .accessibilityLabel("No grade")
            .accessibilityAddTraits(grade == nil ? .isSelected : [])
            ForEach(1...10, id: \.self) { value in
                Button { grade = value } label: {
                    Text("\(value)")
                        .monospacedDigit()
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

private extension View {
    /// An explicit button style, so each chip takes only its own taps in a form row.
    @ViewBuilder
    func chip(isChosen: Bool, shape: ButtonBorderShape) -> some View {
        if isChosen {
            buttonStyle(.borderedProminent).buttonBorderShape(shape)
        } else {
            buttonStyle(.bordered).buttonBorderShape(shape)
        }
    }
}

/// Lays its views out left to right, starting a new line when the next one does not fit. A view wider than the row
/// on its own gets the row's width, so nothing reaches past the edge.
struct WrappingRow: Layout {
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
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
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
