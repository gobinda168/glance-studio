import GlanceCore
import GlanceKit
import SwiftUI

/// The panel's look (the replica's `.ny`): the session that needs the user, what it asks, the answers, then the others.
struct NeedsYouPanelView: View {
    struct Actions {
        let close: () -> Void
        let open: () -> Void
        let resume: () -> Void
        let measured: (CGFloat) -> Void
    }

    @ObservedObject var model: NeedsYouPanelModel
    let actions: Actions
    @State private var contentHeight: CGFloat = 0
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    /// The session's part scrolls past this; the header, the answers' list and a small screen stay in view.
    private var limit: CGFloat { min(620, (NSScreen.main?.visibleFrame.height ?? 800) - 300) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(StudioColors.line2).frame(height: 1)
            if let item = model.item {
                ScrollView {
                    current(item)
                        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .frame(height: contentHeight > 0 ? min(contentHeight, limit) : limit)
                .id(item.id)
                if !model.round.others.isEmpty { others }
            } else {
                Text(emptyText)
                    .font(.studio(13)).foregroundStyle(StudioColors.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 18)
            }
        }
        .frame(width: NeedsYouPanel.width)
        .background(reduceTransparency ? AnyShapeStyle(StudioColors.solid) : AnyShapeStyle(.thickMaterial))
        .clipShape(Self.shape)
        .overlay(Self.shape.strokeBorder(StudioColors.line3, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actions.measured($0) }
        .padding(NeedsYouPanel.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: model.focusField) { DispatchQueue.main.async { if model.wantsField { fieldFocused = true } } }
        .onChange(of: model.leaveField) { fieldFocused = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sessions that need you")
    }

    private var emptyText: String {
        guard model.settled else { return "Reading your sessions…" }
        let working = BoardModel.shared.callsWorking
        if working == 0 { return "Nothing is running." }
        return "\(working) \(working == 1 ? "session is" : "sessions are") working. The orb lights up when one needs an answer."
    }

    // MARK: Header

    private var header: some View {
        let count = model.round.queue.count
        return HStack(spacing: 8) {
            Circle().fill(StudioColors.coral).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(count == 0 ? (model.settled ? "All caught up" : "Needs you") : "\(count) \(count == 1 ? "session needs" : "sessions need") you")
                .font(.studio(13, .semibold)).foregroundStyle(StudioColors.ink)
                .fixedSize()
            Text(model.note ?? "")
                .font(.studio(11.5, .medium)).foregroundStyle(StudioColors.ok)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
            BoardKey("⌃⌥A")
            BoardCardAction(icon: .close, title: "Close (Esc)", revealed: true, action: actions.close)
        }
        .padding(.leading, 16).padding(.trailing, 8)
        .frame(height: 44)
    }

    // MARK: The session

    private func current(_ item: NeedsYouItem) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Text(item.title)
                    .font(.studio(16, .semibold)).foregroundStyle(StudioColors.ink)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                StudioButton(title: "Open", hint: "⌥O", style: .quiet, height: 26, action: actions.open).padding(.trailing, -8)
            }
            HStack(spacing: 5) {
                Text(item.session.project).lineLimit(1).layoutPriority(1)
                if let branch = item.session.branch {
                    StudioIcon(.branch, size: 11)
                    Text(branch).font(.studioMono(11)).lineLimit(1).truncationMode(.middle)
                }
                BoardSourceTag(place: item.session.place)
                Spacer(minLength: 6)
                BoardAgo(prefix: "", date: item.session.activity).foregroundStyle(StudioColors.amber).fixedSize()
            }
            .font(.studio(11.5)).foregroundStyle(StudioColors.muted)
            .padding(.top, 4)
            if item.isOneOfSeveral {
                Text("Session: \(item.session.title)").font(.studio(12)).foregroundStyle(StudioColors.body).lineLimit(1).padding(.top, 4)
            }
            context(item).padding(.top, 12)
            ask(item)
            explanation.padding(.top, 10)
            if let problem = model.problem {
                Text(problem).font(.studio(12, .medium)).foregroundStyle(StudioColors.danger)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            answers(item)
        }
    }

    @ViewBuilder private func context(_ item: NeedsYouItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let asked = item.asked, item.session.place.isTypedHere {
                line("You asked") { Text(asked).lineLimit(2) }
            }
            if let said = item.said {
                line("Claude") { NeedsYouMessage(text: said) }
            }
        }
        .font(.studio(12.5)).foregroundStyle(StudioColors.body)
    }

    private func line(_ label: String, @ViewBuilder _ text: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).foregroundStyle(StudioColors.muted).frame(width: 62, alignment: .leading)
            text().frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// What it wants now.
    @ViewBuilder private func ask(_ item: NeedsYouItem) -> some View {
        if let prompt = item.prompt {
            question(BoardModel.promptTitle(prompt))
            if model.way == .dialog, let plan = BoardPromptGuard.plan(prompt) {
                GlanceMarkdown(markdown: plan, size: 12.5, lineSpacing: 4, open: nil).padding(.top, 8)
            } else if !prompt.screen.detail.isEmpty {
                BoardPromptDetail(prompt: prompt).id(prompt.call.id).padding(.top, 8)
            }
        } else if let needs = item.needs {
            question(needs)
        } else if item.reason != .replied {
            HStack(spacing: 8) {
                if item.reason == .failed { StudioIcon(.alert, size: 13) }
                Text(item.why).font(.studio(12.5, .medium)).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(item.reason == .failed ? StudioColors.danger : StudioColors.body)
            .padding(.top, 14)
            .accessibilityElement(children: .combine)
        }
    }

    private func question(_ text: String) -> some View {
        Text(text).font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 16)
    }

    @ViewBuilder private var explanation: some View {
        switch model.explanation {
        case .none:
            StudioButton(title: "Explain simply", hint: "⌥E", style: .quiet, height: 26) { model.explainSimply() }
                .padding(.leading, -12)
                .help("Asks Claude to explain this in plain words")
        case .running(let text):
            Text(text.isEmpty ? "Claude is reading the session…" : text)
                .font(.studio(12.5)).foregroundStyle(text.isEmpty ? StudioColors.tealInk : StudioColors.body)
                .fixedSize(horizontal: false, vertical: true)
        case .done(let text):
            Text(text).font(.studio(12.5)).foregroundStyle(StudioColors.body)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .failed(let why):
            HStack(spacing: 8) {
                Text(why).font(.studio(12)).foregroundStyle(StudioColors.danger).fixedSize(horizontal: false, vertical: true)
                StudioButton(title: "Try again", style: .quiet, height: 26) { model.explainSimply() }
            }
        }
    }

    // MARK: Answers

    @ViewBuilder private func answers(_ item: NeedsYouItem) -> some View {
        switch item.session.place {
        case .claudeApp:
            elsewhere("This one runs in the Claude app, so answer it there.")
            StudioButton(title: "Open in Claude", style: .primary, action: actions.open).padding(.top, 12)
        case .external(let name):
            elsewhere("This one runs in \(name), so answer it there.")
        case .nowhere:
            StudioButton(title: "Resume in a new tab", icon: .refresh, action: actions.resume).padding(.top, 12)
        case .studio:
            if item.prompt != nil, model.way == .open {
                elsewhere("Glance can't show everything this would approve.")
                StudioButton(title: "Open to answer", style: .primary, action: actions.open).padding(.top, 12)
            }
            let rows = model.answers
            if !rows.isEmpty {
                let hasNotes = rows.contains { $0.option.note != nil || $0.option.checked != nil }
                VStack(spacing: 6) {
                    ForEach(rows) { row in
                        NeedsYouAnswer(row: row, primary: row.position == 0 && !hasNotes && item.prompt?.kind != .plan) { model.answer(row.answer) }
                    }
                    if model.canSubmit {
                        StudioButton(title: "Submit", style: .primary) { model.answer(.submit) }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .disabled(model.isPaused || model.isSending)
                .padding(.top, 12)
            }
            if model.takesText { field(item).padding(.top, 8) }
        }
    }

    private func elsewhere(_ text: String) -> some View {
        Text(text).font(.studio(12.5, .medium)).foregroundStyle(StudioColors.body)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 14)
    }

    private func field(_ item: NeedsYouItem) -> some View {
        let empty = model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let placeholder = switch item.prompt?.kind {
        case .question: "Or type your own answer"
        case .permission: "Or tell Claude what to do instead"
        case .plan: "Or say what should change"
        case nil: "Reply to Claude"
        }
        return HStack(alignment: .bottom, spacing: 6) {
            TextField("", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.studio(13)).foregroundStyle(StudioColors.ink)
                .lineLimit(1...5)
                .focused($fieldFocused)
                // Drawn here: the field's own fades out on the panel's material.
                .background(alignment: .leading) {
                    if model.draft.isEmpty {
                        Text(placeholder).font(.studio(13)).foregroundStyle(StudioColors.muted).lineLimit(1).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(placeholder)
                .padding(.vertical, 5)
                .onAppear { DispatchQueue.main.async { if model.wantsField { fieldFocused = true } } }
            Button { model.send() } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(StudioColors.onCoral)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(StudioColors.coral))
            }
            .buttonStyle(.plain)
            .disabled(empty || model.isSending || model.isPaused)
            .opacity(empty ? 0.4 : 1)
            .help("Send (⌘↩)")
            .accessibilityLabel("Send")
        }
        .padding(.leading, 12).padding(4)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.field))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(fieldFocused ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
    }

    // MARK: The others

    private var others: some View {
        let rows = model.round.others
        return VStack(spacing: 0) {
            Rectangle().fill(StudioColors.line2).frame(height: 1)
            HStack(spacing: 6) {
                Text("Also waiting").font(.studio(11.5, .medium)).foregroundStyle(StudioColors.muted)
                BoardKey("⌥↓")
                Spacer()
                StudioButton(title: "Later", hint: "⌥L", style: .quiet, height: 26) { model.putOff() }
                    .help("Moves this one to the end")
            }
            .padding(.leading, 16).padding(.trailing, 4).padding(.top, 6)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { row in NeedsYouRow(item: row) { model.pick(row.id) } }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
            }
            .frame(height: min(CGFloat(rows.count) * 32 + 8, 168))
        }
        .background(StudioColors.hover.opacity(0.5))
    }
}

private extension BoardCard.Place {
    /// The user's words there are Studio's or a terminal's; the Claude app's sessions aren't followed, so it isn't known.
    var isTypedHere: Bool { if case .claudeApp = self { false } else { true } }
}

/// Claude's last message, whole: it scrolls when long and opens at its end, where it asks.
struct NeedsYouMessage: View {
    let text: String
    @State private var height: CGFloat = 0
    private static let limit: CGFloat = 150

    var body: some View {
        ScrollView {
            GlanceMarkdown(markdown: text, size: 12.5, lineSpacing: 4, open: nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.visible)
        .frame(height: height > 0 ? min(height, Self.limit) : 18)
    }
}

struct NeedsYouAnswer: View {
    let row: PendingPrompt.Shown
    let primary: Bool
    /// Off where no key answers.
    var showsKey = true
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(alignment: row.option.note == nil ? .center : .top, spacing: 10) {
                if showsKey, row.position < 4 { BoardKey("⌥\(row.position + 1)") }
                if let checked = row.option.checked {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14)).foregroundStyle(checked ? StudioColors.coral : StudioColors.muted)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.option.label)
                        .font(.studio(12.5, primary ? .semibold : .medium))
                        .foregroundStyle(primary ? StudioColors.onCoral : StudioColors.ink)
                    if let note = row.option.note { Text(note).font(.studio(12)).foregroundStyle(StudioColors.muted) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 6)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(primary ? (hovering ? StudioColors.coralHover : StudioColors.coral) : hovering ? StudioColors.hover : .clear))
            .overlay { if !primary { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(StudioColors.line3, lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.6)
        .onHover { hovering = $0 }
        .accessibilityLabel([row.option.label, row.option.note].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(row.option.checked == true ? .isSelected : [])
    }
}

private struct NeedsYouRow: View {
    let item: NeedsYouItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                TaskDot(lane: .needsYou, mine: false, failing: item.reason == .failed)
                Text(item.isOneOfSeveral ? "\(item.title) · \(item.session.title)" : item.title)
                    .font(.studio(12.5, .medium)).foregroundStyle(StudioColors.ink).lineLimit(1)
                Spacer(minLength: 8)
                Text(item.reason == .failed ? "Check failed" : item.why).font(.studio(11.5)).foregroundStyle(StudioColors.muted).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(item.title), \(item.why)")
    }
}
