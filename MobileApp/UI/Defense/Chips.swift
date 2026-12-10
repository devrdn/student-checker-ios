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

/// The largest a Grade or score chip gets at accessibility sizes: five still fit on a line of an iPhone.
let largestChipSide: CGFloat = 60

/// The score of one Asked Question, 1–10, one tap. Outlined rounded rectangles, so a row of scores never looks like
/// the round, filled Defense Grade chips.
///
/// Up to the largest standard text size the cells form two lines of five, 1–5 over 6–10: each cell is a fifth of the
/// row wide (about 60 pt on a 375 pt phone) and at least 44 pt high, so every score is a full touch target. The touch
/// areas meet, while the drawn boxes inside are smaller and keep a gap, so the teacher sees which box a tap hits. At
/// accessibility sizes the cells wrap as squares of at least 44 pt and no bigger than `largestChipSide`.
struct ScoreChips: View {
    @Binding var score: Int?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var boxHeight: CGFloat = 32

    var body: some View {
        if typeSize.isAccessibilitySize {
            let square = min(max(side, 44), largestChipSide)
            WrappingRow(spacing: 6) {
                ForEach(1...10, id: \.self) { value in
                    cell(value, boxHeight: square - 6, inset: 2)
                        .frame(width: square, height: square)
                }
            }
        } else {
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach([1, 6], id: \.self) { first in
                    GridRow {
                        ForEach(first..<first + 5, id: \.self) { value in
                            cell(value, boxHeight: boxHeight, inset: 5)
                                .frame(maxWidth: .infinity, minHeight: max(side, 44))
                        }
                    }
                }
            }
        }
    }

    /// The touch area fills the cell; the drawn box is `boxHeight` high and `inset` in from each side.
    private func cell(_ value: Int, boxHeight: CGFloat, inset: CGFloat) -> some View {
        let isChosen = score == value
        return Button { score = isChosen ? nil : value } label: {
            Text("\(value)")
                .font(.callout.weight(isChosen ? .bold : .regular))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(isChosen ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: boxHeight)
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(isChosen ? Color.accentColor : Color.clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isChosen ? Color.accentColor : Color.secondary, lineWidth: 1)
                }
                .padding(.horizontal, inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel("Score \(value)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

#Preview {
    @Previewable @State var score: Int? = 7
    Form { ScoreChips(score: $score) }
}
