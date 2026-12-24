import GlanceCore
import SwiftUI

/// Claude writes names as code in these too.
private func marked(_ text: String) -> Text {
    Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
}

/// A short reply's picture (the replica's `.cv-chains`): boxes in a row, the last one says how it ends. Where a row doesn't fit
/// (the peek), the boxes go under each other.
struct ReplyFlowView: View {
    let flow: ReplyFlow

    var body: some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 14) { ForEach(rows, id: \.offset) { across($0.element) } }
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
                if index > 0 { arrow("arrow.right").frame(width: 28) }
                // The ideal width decides whether the row fits.
                box(one).frame(minWidth: 0, idealWidth: 104, maxWidth: .infinity, maxHeight: .infinity).background(fill(one))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func down(_ row: ReplyFlow.Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !row.name.isEmpty { name(row).padding(.bottom, 6) }
            ForEach(Array(row.boxes.enumerated()), id: \.offset) { index, one in
                if index > 0 { arrow("arrow.down").frame(maxWidth: .infinity).frame(height: 20) }
                box(one).frame(maxWidth: .infinity).background(fill(one))
            }
        }
    }

    private func name(_ row: ReplyFlow.Row) -> some View {
        Text(row.name).font(.studio(12, .medium)).foregroundStyle(StudioColors.muted)
    }

    private func arrow(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(StudioColors.muted).accessibilityHidden(true)
    }

    private func box(_ box: ReplyFlow.Box) -> some View {
        HStack(spacing: 6) {
            // A shape as well as a colour.
            if box.end != .none { Image(systemName: box.end == .good ? "checkmark" : "xmark").font(.system(size: 11, weight: .semibold)).accessibilityLabel(box.end == .good ? "Good" : "Bad") }
            marked(box.text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .font(.studio(13, .medium))
        .foregroundStyle(box.end == .good ? StudioColors.ok : box.end == .bad ? StudioColors.danger : StudioColors.ink)
        .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 44)
    }

    private func fill(_ box: ReplyFlow.Box) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(box.end == .good ? StudioColors.okFill : box.end == .bad ? StudioColors.dangerFill : StudioColors.card)
    }
}

/// The choices a reply ends with, each with what is for and against it. `choose` nil: an older reply, or one shown elsewhere.
struct ReplyOptionsView: View {
    let options: ReplyOptions
    let choose: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !options.question.isEmpty {
                marked(options.question).font(.studio(15, .semibold)).foregroundStyle(StudioColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    ForEach(Array(stride(from: 0, to: options.choices.count, by: 2)), id: \.self) { start in
                        GridRow {
                            option(start).frame(idealWidth: 260, maxWidth: .infinity)
                            if start + 1 < options.choices.count { option(start + 1).frame(idealWidth: 260, maxWidth: .infinity) }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) { ForEach(options.choices.indices, id: \.self) { option($0) } }
            }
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                marked(choice.name).font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if choice.isPick { Text("Claude's pick").font(.studio(11, .medium)).foregroundStyle(StudioColors.coralInk).fixedSize() }
            }
            ForEach(choice.pros, id: \.self) { line("plus", $0, StudioColors.ok, "For") }
            ForEach(choice.cons, id: \.self) { line("minus", $0, StudioColors.muted, "Against") }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? StudioColors.hover : StudioColors.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(hovering ? StudioColors.coral : StudioColors.line, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func line(_ symbol: String, _ text: String, _ color: Color, _ spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(color).frame(width: 12).accessibilityLabel(spoken)
            marked(text).font(.studio(12.5)).foregroundStyle(StudioColors.body).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
