import GlanceCore
import SwiftUI

/// Claude writes names as code in these too.
func replyLine(_ text: String) -> Text {
    Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
}

/// A short reply's picture (the replica's `.cv-chains`): boxes in a row, the last one says how it ends. Where a row doesn't fit
/// (the peek), the boxes go under each other.
struct ReplyFlowView: View {
    let flow: ReplyFlow

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // The ideal width decides: under it the boxes stand under each other.
            VStack(alignment: .leading, spacing: 14) { ForEach(rows, id: \.offset) { across($0.element) } }
                .frame(minWidth: 0, idealWidth: 620, maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 18) { ForEach(rows, id: \.offset) { down($0.element) } }
        }
        .accessibilityElement(children: .combine)
    }

    private var rows: [(offset: Int, element: ReplyFlow.Row)] { Array(flow.rows.enumerated()) }
    private var named: Bool { flow.rows.contains { !$0.name.isEmpty } }

    private func across(_ row: ReplyFlow.Row) -> some View {
        HStack(spacing: 0) {
            if named { name(row).lineLimit(2).frame(width: 64, alignment: .leading) }
            ForEach(Array(row.boxes.enumerated()), id: \.offset) { index, one in
                if index > 0 { arrow(down: false) }
                box(one, tall: 52).frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity).background(fill(one))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func down(_ row: ReplyFlow.Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !row.name.isEmpty { name(row).padding(.bottom, 6) }
            ForEach(Array(row.boxes.enumerated()), id: \.offset) { index, one in
                if index > 0 { arrow(down: true).frame(maxWidth: .infinity) }
                box(one, tall: 44).frame(maxWidth: .infinity).background(fill(one))
            }
        }
    }

    private func name(_ row: ReplyFlow.Row) -> some View {
        Text(row.name).font(.studio(12, .medium)).foregroundStyle(StudioColors.muted)
    }

    private func arrow(down: Bool) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 4, y: 4)); path.addLine(to: CGPoint(x: down ? 17 : 23, y: 4))
            let tip = path.currentPoint!
            path.move(to: CGPoint(x: tip.x - 3.5, y: 0.5)); path.addLine(to: tip); path.addLine(to: CGPoint(x: tip.x - 3.5, y: 7.5))
        }
        .stroke(StudioColors.muted, lineWidth: 1.5)
        .frame(width: down ? 20 : 28, height: 8)
        .rotationEffect(.degrees(down ? 90 : 0))
        .frame(width: down ? 8 : 28, height: down ? 20 : 8)
        .accessibilityHidden(true)
    }

    private func box(_ box: ReplyFlow.Box, tall: CGFloat) -> some View {
        // A shape as well as a colour, on the line of the first word.
        let mark = Text(Image(systemName: box.end == .good ? "checkmark" : "xmark")).font(.system(size: 10.5, weight: .semibold))
            .accessibilityLabel(box.end == .good ? "Good:" : "Bad:")
        return Balanced {
            (box.end == .none ? replyLine(box.text) : mark + Text("  ") + replyLine(box.text))
                .lineSpacing(0.6).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .font(.studio(13, .medium))
        .foregroundStyle(box.end == .good ? StudioColors.ok : box.end == .bad ? StudioColors.danger : StudioColors.ink)
        .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: tall)
    }

    private func fill(_ box: ReplyFlow.Box) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(box.end == .good ? StudioColors.ok.opacity(0.1) : box.end == .bad ? StudioColors.danger.opacity(0.1) : StudioColors.card)
    }
}

/// The choices a reply ends with, each with what is for and against it. `choose` nil: an older reply, or one shown elsewhere.
struct ReplyOptionsView: View {
    let options: ReplyOptions
    let choose: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !options.question.isEmpty {
                replyLine(options.question).font(.studio(15, .semibold)).foregroundStyle(StudioColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            OptionCards { ForEach(options.choices.indices, id: \.self) { option($0) } }
        }
    }

    private func option(_ index: Int) -> some View {
        ReplyOption(choice: options.choices[index], choose: choose)
    }
}

private struct ReplyOption: View {
    let choice: ReplyOptions.Choice
    let choose: ((String) -> Void)?
    @State private var hovering = false

    var body: some View {
        if let choose {
            Button { choose(choice.name) } label: { card }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("Send this as your answer")
        } else {
            card.accessibilityElement(children: .combine)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                replyLine(choice.name).font(.studio(13, .semibold)).foregroundStyle(StudioColors.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if choice.isPick { Text("Claude's pick").font(.studio(11, .medium)).foregroundStyle(StudioColors.coralInk).fixedSize() }
            }
            .padding(.bottom, 4)
            ForEach(choice.pros, id: \.self) { line("plus", $0, StudioColors.ok, "For") }
            ForEach(choice.cons, id: \.self) { line("minus", $0, StudioColors.danger, "Against") }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hovering ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func line(_ symbol: String, _ text: String, _ color: Color, _ spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)).foregroundStyle(color).frame(width: 12, alignment: .leading).accessibilityLabel(spoken)
            replyLine(text).font(.studio(12)).lineSpacing(3.5).padding(.vertical, 1.75).foregroundStyle(StudioColors.body).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Three choices side by side, else two in a row; under each other where there is no room. The cards of a row are as tall as its
/// tallest. Not a `Grid`: that keeps a row as tall as its first guess at the width.
private struct OptionCards: Layout {
    private let gap: CGFloat = 10

    private func rows(_ subviews: Subviews, width: CGFloat) -> (card: CGFloat, rows: [(cards: ArraySlice<LayoutSubview>, height: CGFloat)]) {
        let columns = width < 620 ? 1 : subviews.count == 3 ? 3 : 2
        let card = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return (card, stride(from: 0, to: subviews.count, by: columns).map { start in
            let cards = Array(subviews)[start..<min(start + columns, subviews.count)]
            return (cards, cards.map { $0.sizeThatFits(ProposedViewSize(width: card, height: nil)).height }.max() ?? 0)
        })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 620, height: 0)).width
        let heights = rows(subviews, width: width).rows.map(\.height)
        return CGSize(width: width, height: heights.reduce(0, +) + gap * CGFloat(max(0, heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (card, rows) = rows(subviews, width: bounds.width)
        var y = bounds.minY
        for row in rows {
            for (index, view) in row.cards.enumerated() {
                view.place(at: CGPoint(x: bounds.minX + CGFloat(index) * (card + gap), y: y), proposal: ProposedViewSize(width: card, height: row.height))
            }
            y += row.height + gap
        }
    }
}

/// Text whose lines are about as long as each other: the narrowest width that takes no more lines.
struct Balanced: Layout {
    private func width(_ view: LayoutSubview, in width: CGFloat) -> CGFloat {
        func height(_ width: CGFloat) -> CGFloat { view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let full = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
        // One line, or no width to speak of.
        guard width.isFinite, full.height > view.sizeThatFits(.unspecified).height + 1 else { return full.width }
        var low = width / 2, high = width
        while high - low > 4 {
            let middle = (low + high) / 2
            if height(middle) > full.height + 1 { low = middle } else { high = middle }
        }
        return high
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        guard let offered = proposal.width else { return view.sizeThatFits(proposal) }
        return view.sizeThatFits(ProposedViewSize(width: width(view, in: offered), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
