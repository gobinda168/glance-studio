import GlanceCore
import SwiftUI

/// A reply's table: columns as wide as their words want while they fit, the long ones sharing what is left. One with
/// more columns than the page is wide scrolls sideways.
struct MarkdownTableView<Cell: View>: View {
    let table: MarkdownTable
    /// In a document: no card, only a line under the header.
    var isPlain = false
    /// A cell's words; true for the header's.
    @ViewBuilder let cell: (String, Bool) -> Cell

    /// Below this a column is hard to read.
    private static var narrowest: CGFloat { 104 }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            TableColumns(count: table.header.count, isEven: !isPlain) {
                ForEach(table.header.indices, id: \.self) { placed(table.header[$0], column: $0, header: true) }
                ForEach(table.rows.indices, id: \.self) { row in
                    ForEach(table.header.indices, id: \.self) { column in
                        placed(table.rows[row][column], column: column, header: false)
                            .overlay(alignment: .top) { if row == 0 || !isPlain { Rectangle().fill(isPlain ? StudioColors.line3 : StudioColors.line2).frame(height: 1) } }
                    }
                }
            }
            .containerRelativeFrame(.horizontal) { width, _ in max(width, CGFloat(table.header.count) * Self.narrowest) }
        }
        .background(isPlain ? .clear : StudioColors.card)
        .clipShape(RoundedRectangle(cornerRadius: isPlain ? 0 : 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(isPlain ? .clear : StudioColors.line, lineWidth: 1))
    }

    private func placed(_ text: String, column: Int, header: Bool) -> some View {
        let side = table.sides[column]
        return cell(text, header)
            .multilineTextAlignment(side == .trailing ? .trailing : side == .center ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, isPlain ? 0 : 14).padding(.trailing, isPlain ? 12 : 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side == .trailing ? .topTrailing : side == .center ? .top : .topLeading)
    }
}

/// Cells in rows of `count`. `Grid` keeps a row as tall as its words were at the width it tried first.
private struct TableColumns: Layout {
    let count: Int
    /// Room left over goes to every column alike, or to each by its width.
    let isEven: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(in: proposal.width, subviews)
        return CGSize(width: widths.reduce(0, +), height: heights(widths, subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = widths(in: bounds.width, subviews)
        var y = bounds.minY
        for (row, height) in heights(widths, subviews).enumerated() {
            var x = bounds.minX
            for column in 0..<count {
                subviews[row * count + column].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: widths[column], height: height))
                x += widths[column]
            }
            y += height
        }
    }

    private func widths(in width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        var widths = (0..<count).map { column in
            stride(from: column, to: subviews.count, by: count).map { subviews[$0].sizeThatFits(.unspecified).width }.max() ?? 0
        }
        guard let width, width.isFinite else { return widths }
        // From the narrowest up: a column that wants less than an even share leaves the rest to the wider ones.
        var left = width
        for (index, column) in widths.indices.sorted(by: { widths[$0] < widths[$1] }).enumerated() {
            widths[column] = min(widths[column], left / CGFloat(count - index))
            left -= widths[column]
        }
        let wanted = max(1, widths.reduce(0, +))
        return widths.map { $0 + (isEven ? left / CGFloat(count) : left * $0 / wanted) }
    }

    private func heights(_ widths: [CGFloat], _ subviews: Subviews) -> [CGFloat] {
        stride(from: 0, to: subviews.count, by: count).map { row in
            (0..<count).map { subviews[row + $0].sizeThatFits(ProposedViewSize(width: widths[$0], height: nil)).height }.max() ?? 0
        }
    }
}
