import SwiftUI

/// Lays its views out left to right, starting a new line when the next one does not fit. A view wider than the row
/// on its own is asked to fit the row's width (a view that insists on its own width keeps it).
///
/// With `itemWidth`, the views form a grid: as many even columns of at least that width as fit (two at the least, so
/// at the largest text sizes two still sit side by side), and the views of a line share its height. Rows of the same
/// width get the same columns, so the views line up from row to row.
struct WrappingRow: Layout {
    var spacing: CGFloat
    var itemWidth: CGFloat? = nil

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
        let sharedWidth = itemWidth.map { gridColumnWidth(item: $0, row: width) }
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        var lineStart = 0
        /// In a grid, the views of the finished line all take its height.
        func closeLine() {
            guard sharedWidth != nil else { return }
            for index in lineStart..<frames.count { frames[index].size.height = lineHeight }
        }
        for subview in subviews {
            var size: CGSize
            if let sharedWidth {
                size = CGSize(width: sharedWidth, height: subview.sizeThatFits(ProposedViewSize(width: sharedWidth, height: nil)).height)
            } else {
                size = subview.sizeThatFits(.unspecified)
                if size.width > width {
                    size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                }
            }
            if origin.x > 0, origin.x + size.width > width {
                closeLine()
                origin = CGPoint(x: 0, y: origin.y + lineHeight + spacing)
                lineHeight = 0
                lineStart = frames.count
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        closeLine()
        return frames
    }

    /// As many columns of at least `item` as the row holds (two at the least), widened to fill the row evenly.
    private func gridColumnWidth(item: CGFloat, row: CGFloat) -> CGFloat {
        guard row.isFinite, row > 0 else { return item }
        let columns = max(((row + spacing) / (item + spacing)).rounded(.down), 2)
        return max((row - (columns - 1) * spacing) / columns, 0)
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

/// The score of one Asked Question: ten round chips 1–10 in a row that wraps. The same size as the Grade chips, with a
/// lighter font; never below the 44 pt touch target.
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
