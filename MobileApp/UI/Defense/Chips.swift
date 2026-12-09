import SwiftUI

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

extension View {
    /// An explicit button style, so each chip takes only its own taps in a form row. The chosen chip is prominent, so
    /// the system picks its label colour.
    @ViewBuilder
    func chip(isChosen: Bool, shape: ButtonBorderShape) -> some View {
        if isChosen {
            buttonStyle(.borderedProminent).buttonBorderShape(shape)
        } else {
            buttonStyle(.bordered).buttonBorderShape(shape)
        }
    }
}

/// The score of one Asked Question: ten round chips 1–10 in a row that wraps. Smaller than the Grade chips (the score
/// is the lesser choice) but never below the 44 pt touch target.
struct ScoreChips: View {
    @Binding var score: Int?
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var stylePadding: CGFloat = 14
    private var content: CGFloat { max(diameter - stylePadding, 0) }

    var body: some View {
        WrappingRow(spacing: 6) {
            ForEach(1...10, id: \.self) { value in
                Button { score = score == value ? nil : value } label: {
                    Text("\(value)")
                        .font(.callout)
                        .monospacedDigit()
                        .frame(width: content, height: content)
                }
                .chip(isChosen: score == value, shape: .circle)
                .accessibilityLabel("Score \(value)")
                .accessibilityAddTraits(score == value ? .isSelected : [])
            }
        }
    }
}

#Preview {
    @Previewable @State var score: Int? = 7
    Form { ScoreChips(score: $score) }
}
