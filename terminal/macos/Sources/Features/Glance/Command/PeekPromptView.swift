import GlanceCore
import GlanceKit
import SwiftUI

/// The dialog a peeked session waits on: the whole of what Yes approves, and its answers. Without the whole there is no Yes.
struct PeekPromptView: View {
    let item: NeedsYouItem
    @ObservedObject var answer: PeekAnswer
    let open: () -> Void

    var body: some View {
        if let prompt = item.prompt {
            VStack(alignment: .leading, spacing: 10) {
                Text(BoardModel.promptTitle(prompt))
                    .font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if item.way == .dialog, let plan = BoardPromptGuard.plan(prompt) {
                    GlanceMarkdown(markdown: plan, size: 13, lineSpacing: 4, open: nil)
                } else if !prompt.screen.detail.isEmpty {
                    BoardPromptDetail(prompt: prompt).id(prompt.call.id)
                }
                if item.way == .open {
                    Text("Glance can't show everything this would approve.").font(.studio(12)).foregroundStyle(StudioColors.muted)
                    StudioButton(title: "Open to answer", style: .primary, action: open)
                } else if answer.sent {
                    Label("Answered", systemImage: "checkmark").font(.studio(12, .medium)).foregroundStyle(StudioColors.ok).frame(minHeight: 30)
                } else {
                    answers(prompt).disabled(answer.isPaused || answer.isSending)
                }
            }
        }
    }

    @ViewBuilder private func answers(_ prompt: PendingPrompt) -> some View {
        let rows = item.answers
        if prompt.kind == .permission, let short = Peek.short(rows.map(\.option.label)), rows.allSatisfy({ $0.option.note == nil }) {
            HStack(spacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    let name = short.names[index]
                    StudioButton(title: name, style: name == "Yes" ? .primary : .secondary, enabled: !answer.isPaused && !answer.isSending) {
                        answer.answer(row.answer, for: item)
                    }
                    .accessibilityLabel(row.option.label)
                }
            }
            if let always = short.always {
                Text("Always: " + always).font(.studio(11.5)).foregroundStyle(StudioColors.muted).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(spacing: 8) {
                ForEach(rows) { row in
                    NeedsYouAnswer(row: row, primary: false, showsKey: false) { answer.answer(row.answer, for: item) }
                }
                if item.canSubmit {
                    StudioButton(title: "Submit", style: .primary) { answer.answer(.submit, for: item) }.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
}
