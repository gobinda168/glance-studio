import GlanceCore
import GlanceKit
import SwiftUI

/// One session beside the board (the replica's `.pk`): how far it is, what it asks, what it found. Only its Open leaves Command.
struct PeekView: View {
    static let width: CGFloat = 372

    let facts: PeekFacts
    let window: NSWindow?
    @ObservedObject private var model = BoardModel.shared
    @StateObject private var answer = PeekAnswer()
    @State private var talk = false

    private var session: BoardCard { facts.session }

    var body: some View {
        VStack(spacing: 0) {
            header
            if facts.card.sessions.count > 1 { sessions }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    if !facts.steps.isEmpty { PeekSteps(steps: facts.steps) }
                    PeekPromptView(item: facts.item, answer: answer, open: open)
                    if !facts.lines.isEmpty { lines }
                    if let said = facts.said { NeedsYouMessage(text: said) }
                    if !facts.pictures.isEmpty { pictures }
                    let agents = CommandWatch.shared.agents[session.id] ?? [], servers = model.peekedServers
                    if !agents.isEmpty || !servers.isEmpty { PeekRunning(agents: agents, servers: servers) }
                    if let row = model.peekedBranch { BranchLine(row: row) }
                    if !facts.turns.isEmpty { conversation }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            }
            .id(session.id)
            footer
        }
        .background(StudioColors.bar)
        .overlay(alignment: .leading) { Rectangle().fill(StudioColors.line).frame(width: 1) }
        .onChange(of: facts.item, initial: true) { answer.show(facts.item) }
        .onChange(of: session.id) { talk = false }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(facts.card.title)
    }

    private func open() { TaskActions.leave(session, of: facts.card, from: window) }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 2) {
            VStack(alignment: .leading, spacing: 5) {
                Text(facts.card.title)
                    .font(.studio(15, .semibold)).foregroundStyle(StudioColors.ink)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 7) {
                    TaskDot(lane: facts.need.lane, mine: false, failing: failing)
                    Text(facts.need.lane == .working ? "Working" : facts.need.why).lineLimit(1)
                    BoardAgo(prefix: "", date: session.activity).foregroundStyle(StudioColors.muted).fixedSize()
                }
                .font(.studio(12, .medium)).foregroundStyle(TaskDot.ink(facts.need.lane, failing: failing))
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if facts.card.todo != nil, facts.card.lane != .done {
                BoardCardAction(icon: .plus, title: "Start another session on this task", revealed: true) {
                    BoardModel.shared.selection = facts.card.id
                    BoardModel.shared.starting = facts.card.id
                }
            }
            if TaskActions.canTick(facts.card), !TaskActions.isTicked(facts.card) {
                BoardCardAction(icon: .check, title: "Mark done (d)", revealed: true) { TaskActions.tick(facts.card) }
            }
            BoardCardAction(icon: .close, title: "Close (Esc)", revealed: true) {
                BoardModel.shared.show(peek: nil)
                window?.makeFirstResponder(nil)
            }
        }
        .padding(.leading, 20).padding(.trailing, 12).padding(.top, 16).padding(.bottom, 12)
    }

    private var failing: Bool { facts.need.lane == .needsYou && facts.need.rank == 1 }

    private var sessions: some View {
        VStack(spacing: 0) {
            ForEach(facts.card.sessions) { one in
                PeekSessionRow(session: one, selected: one.id == session.id) {
                    BoardModel.shared.show(peek: Peek.Target(card: facts.card.id, session: one.id))
                }
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    // MARK: Body

    private var lines: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 10) {
            ForEach(facts.lines, id: \.label) { line in
                GridRow {
                    Text(line.label).font(.studio(12, .medium)).foregroundStyle(line.bad ? StudioColors.danger : StudioColors.muted)
                        .frame(width: 56, alignment: .leading)
                    Text(line.text).font(.studio(13)).foregroundStyle(StudioColors.ink).lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var pictures: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(facts.pictures) { capture in
                Button { QuickLookPreview.shared.show(WorkStore().mediaFolder(session: session.id).appendingPathComponent(capture.file).path) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        BoardThumbnail(session: session.id, capture: capture, size: CGSize(width: 160, height: 100))
                        Text(capture.caption).font(.studio(11)).foregroundStyle(StudioColors.muted).lineLimit(1)
                    }
                    .frame(width: 160)
                }
                .buttonStyle(.plain)
                .help(capture.caption)
                .accessibilityLabel(capture.caption)
            }
        }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { talk.toggle() } label: {
                HStack(spacing: 6) {
                    StudioIcon(talk ? .chevronDown : .chevronRight, size: 11)
                    Text("Conversation").font(.studio(12, .medium))
                }
                .foregroundStyle(StudioColors.muted).frame(minHeight: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(talk ? "Shown" : "Folded")
            if talk {
                ForEach(facts.turns) { turn in
                    if turn.mine {
                        Text(turn.text).font(.studio(12.5)).foregroundStyle(StudioColors.ink).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioColors.chip))
                    } else {
                        GlanceMarkdown(markdown: turn.text, size: 12.5, lineSpacing: 4, open: nil)
                    }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        let held = BoardActions.isHeld(session)
        return VStack(alignment: .leading, spacing: 6) {
            if held || answer.problem != nil {
                Text(held ? "Your text may be on that tab's line, not sent. Open it to finish." : answer.problem ?? "")
                    .font(.studio(11.5, .medium)).foregroundStyle(StudioColors.danger).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if facts.item.takesText {
                    // Keyed: words for one prompt never land in the next, or in another session.
                    PeekField(item: facts.item, held: held, answer: answer).id(facts.item.draftKey)
                } else {
                    Spacer(minLength: 0)
                }
                if case .nowhere = session.place {
                    StudioButton(title: "Resume", icon: .refresh, style: .quiet, height: 32) { BoardActions.resume(session, from: window) }
                }
                StudioButton(title: openTitle, height: 32, action: open).help("Leaves Command (o)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
        // Asked for where there is no field: the letters are commands again.
        .onChange(of: model.peekField, initial: true) {
            if model.peekField, !facts.item.takesText || held { model.peekField = false }
        }
    }

    private var openTitle: String {
        switch session.place {
        case .studio: "Open"
        case .external(let name): "Transcript (\(name))"
        case .claudeApp: "Open in Claude"
        case .nowhere: "Open recap"
        }
    }
}

/// The reply field: always there where words can go. ↩ sends, Esc gives the board its keys back.
private struct PeekField: View {
    let item: NeedsYouItem
    let held: Bool
    @ObservedObject var answer: PeekAnswer
    @ObservedObject private var model = BoardModel.shared
    @State private var text: String
    @FocusState private var focused: Bool

    init(item: NeedsYouItem, held: Bool, answer: PeekAnswer) {
        (self.item, self.held, self.answer) = (item, held, answer)
        _text = State(initialValue: BoardActions.drafts[item.draftKey] ?? "")
    }

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(alignment: .bottom, spacing: 6) {
            TextField(item.prompt == nil ? "Reply to Claude" : "Or say something else", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.studio(13)).foregroundStyle(StudioColors.ink)
                .lineLimit(1...5).focused($focused).onSubmit(send)
                .padding(.vertical, 5)
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(StudioColors.onCoral)
                    .frame(width: 26, height: 26).background(Circle().fill(StudioColors.coral))
            }
            .buttonStyle(.plain).disabled(empty || answer.isSending || answer.isPaused).opacity(empty ? 0.4 : 1)
            .help("Send (↩)").accessibilityLabel("Send")
        }
        .padding(.leading, 12).padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.background))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
        .disabled(held)
        .onAppear { takeKeyboard() }
        .onChange(of: model.peekField) { takeKeyboard() }
        .onChange(of: focused) {
            model.replyHasKeyboard = focused
            if focused { model.peekField = false }
        }
        .onDisappear { model.replyHasKeyboard = false }
        .onChange(of: text) { BoardActions.drafts[item.draftKey] = text.isEmpty ? nil : text }
    }

    /// Only when asked (r): a field that takes the keyboard by itself would take the board's keys.
    private func takeKeyboard() { if model.peekField, !held { DispatchQueue.main.async { focused = true } } }

    private func send() { answer.send(text, for: item) { text = "" } }
}

struct PeekSteps: View {
    let steps: [Peek.Step]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 0) {
                    mark(step.state).frame(width: 18, height: 18)
                    Text(step.name).font(.studio(12, .medium)).foregroundStyle(ink(step.state) ?? StudioColors.body).padding(.top, 6)
                    Text(step.note.isEmpty ? " " : step.note).font(.studio(11))
                        .foregroundStyle(step.state == .bad || step.state == .yours ? ink(step.state)! : StudioColors.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    // From the step before, up to this one's mark.
                    if index > 0 {
                        GeometryReader { space in
                            Rectangle()
                                .fill(steps[index - 1].state == .done && step.state != .none && step.state != .bad ? StudioColors.ok : StudioColors.line3)
                                .frame(width: max(0, space.size.width - 24), height: 1.5)
                                .offset(x: -space.size.width / 2 + 12, y: 8.25)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([step.name, spoken(step.state), step.note].filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
    }

    @ViewBuilder private func mark(_ state: Peek.Step.State) -> some View {
        switch state {
        case .none: Circle().strokeBorder(StudioColors.line3, lineWidth: 1.5)
        case .now, .yours: Circle().strokeBorder(ink(state)!, lineWidth: 5)
        case .done, .bad:
            Circle().fill(ink(state) ?? StudioColors.ok).overlay {
                Image(systemName: state == .done ? "checkmark" : "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(StudioColors.bar)
            }
        }
    }

    private func ink(_ state: Peek.Step.State) -> Color? {
        switch state {
        case .none, .done: nil
        case .now: StudioColors.tealInk
        case .bad: StudioColors.danger
        case .yours: StudioColors.ok
        }
    }

    private func spoken(_ state: Peek.Step.State) -> String {
        switch state {
        case .none: "not yet"
        case .now: "in progress"
        case .done: "done"
        case .bad: "failed"
        case .yours: ""
        }
    }
}

private struct PeekSessionRow: View {
    let session: BoardCard
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                TaskDot(lane: session.isWaiting ? .needsYou : session.isWorking ? .working : .done, mine: false, failing: false)
                Text(session.title).font(.studio(12.5)).foregroundStyle(selected ? StudioColors.ink : StudioColors.body).lineLimit(1)
                Spacer(minLength: 0)
                BoardSourceTag(place: session.place)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? StudioColors.selection : hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
