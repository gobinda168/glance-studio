import GlanceCore
import GlanceKit
import SwiftUI

/// A task on the board: a row while it has no session (and in Done), else a card with its most urgent session's state
/// and one line. A click shows that session beside the board. `Equatable` over plain values, as `BoardCardView`, so a long
/// board redraws only what changed.
struct TaskCardView: View, Equatable {
    let card: TaskCard
    let focused: Bool
    let starting: Bool
    let window: NSWindow?
    @State private var hovering = false

    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        Group {
            if card.top == nil || card.lane == .done || card.isFinished { row } else { full }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(StudioColors.card))
        .overlay(alignment: .leading) {
            if card.need.rank == 0 { Rectangle().fill(StudioColors.amber).frame(width: 3) }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(focused ? StudioColors.coral : hovering ? StudioColors.line3 : StudioColors.line, lineWidth: focused ? 1.5 : 1))
        .contentShape(shape)
        // The buttons inside take their own taps first.
        .onTapGesture { TaskActions.peek(card) }
        .onHover { hovering = $0 }
        .contextMenu { menu }
        .popover(isPresented: Binding(get: { starting }, set: { if !$0, BoardModel.shared.starting == card.id { BoardModel.shared.starting = nil } }),
                 arrowEdge: .trailing) {
            if let todo = card.todo { TaskStartBox(card: card, todo: todo, window: window) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(card.title), \(card.lane.title), \(card.why)")
        .accessibilityAction(named: card.top == nil ? "Start Claude" : "Show") { TaskActions.peek(card) }
        .accessibilityAction(named: "Open, leaving Command") { if let top = card.top { TaskActions.leave(top, of: card, from: window) } }
    }

    @ViewBuilder private var menu: some View {
        if let todo = card.todo {
            if card.lane != .done { Button(card.sessions.isEmpty ? "Start Claude…" : "Start another session…") { startAnother() } }
            Button("Details") { TaskActions.details(todo, from: window) }
        }
        if TaskActions.canTick(card) { Button(TaskActions.isTicked(card) ? "Reopen" : "Mark done") { TaskActions.tick(card) } }
    }

    private func startAnother() {
        BoardModel.shared.selection = card.id
        BoardModel.shared.starting = card.id
    }

    // MARK: Row

    private var row: some View {
        let done = card.lane == .done
        let ticked = TaskActions.isTicked(card)
        return HStack(alignment: .top, spacing: 9) {
            if TaskActions.canTick(card) {
                Button { TaskActions.tick(card) } label: {
                    Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(ticked ? StudioColors.ok : StudioColors.muted)
                }
                .buttonStyle(.plain)
                .help(ticked ? "Reopen (d)" : "Mark done (d)")
                .accessibilityLabel(ticked ? "Reopen" : "Mark done")
            } else {
                TaskDot(lane: .done, mine: false, failing: false).padding(.top, 5).padding(.horizontal, 3)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title)
                    .font(.studio(13, .medium))
                    .foregroundStyle(done ? StudioColors.body : StudioColors.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !meta.isEmpty { meta.reduce(Text("")) { $0 + $1 }.font(.studio(11.5)).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if card.sessions.count == 1, let top = card.top { BoardSourceTag(place: top.place).padding(.top, 1) }
            if !done && !card.isFinished {
                if let todo = card.todo, todo.priority == .high || todo.priority == .medium {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(todo.priority == .high ? StudioColors.coralInk : StudioColors.amber)
                        .padding(.top, 3)
                        .help("\(todo.priority.title) priority")
                        .accessibilityLabel("\(todo.priority.title) priority")
                }
                BoardCardAction(icon: .play, title: "Start Claude (↵)", revealed: hovering || focused || starting) { startAnother() }
                    .padding(.vertical, -4).padding(.trailing, -4)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
    }

    /// project · due · from · sub-items
    private var meta: [Text] {
        var parts: [Text] = []
        func add(_ text: String, _ color: Color = StudioColors.muted) {
            if !parts.isEmpty { parts.append(Text("  ·  ").foregroundColor(StudioColors.muted)) }
            parts.append(Text(text).foregroundColor(color))
        }
        if card.lane == .working { add(card.why, StudioColors.tealInk) }
        if card.top == nil, card.lane == .needsYou { add(card.why, StudioColors.amber) }
        if let project = card.projectName { add(project) }
        guard let todo = card.todo, card.lane != .done else {
            if card.todo == nil { add(card.why) }
            return parts
        }
        if let due = todo.due {
            let late = Captures.isOverdue(todo, now: Date())
            add(late ? "Overdue" : Captures.dueLabel(due, now: Date()), late ? StudioColors.danger : StudioColors.muted)
        }
        if let source = todo.source, !source.isEmpty { add("from \(source)") }
        if todo.progress.total > 0 { add("\(todo.progress.done)/\(todo.progress.total)") }
        return parts
    }

    // MARK: Card

    @ViewBuilder private var full: some View {
        if let top = card.top {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    Text(card.title)
                        .font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 0) {
                        BoardCardAction(icon: .window, title: "Open, leaving Command (o)", revealed: hovering || focused) {
                            TaskActions.leave(top, of: card, from: window)
                        }
                        BoardCardAction(icon: .check, title: "Mark done (d)", revealed: hovering || focused) { TaskActions.tick(card) }
                    }
                    .padding(.vertical, -4).padding(.trailing, -6)
                }
                stateRow(top).padding(.top, 6)
                if card.lane == .needsYou, let left = card.left {
                    Text(left.text)
                        .font(.studio(12)).foregroundStyle(top.isWaiting ? StudioColors.ink : StudioColors.body)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                if card.lane == .ready, let capture = top.capture {
                    BoardThumbnail(session: top.id, capture: capture, size: CGSize(width: 134, height: 84)).padding(.top, 10)
                        .help(capture.caption)
                }
                HStack(spacing: 10) {
                    if let project = card.projectName { Text(project).font(.studio(11)).foregroundStyle(StudioColors.muted).lineLimit(1) }
                    if case .studio = top.place {} else { BoardSourceTag(place: top.place) }
                    if card.sessions.count > 1 { Text("\(card.sessions.count) sessions").font(.studio(11)).foregroundStyle(StudioColors.muted).fixedSize() }
                    if let pr = card.sessions.lazy.compactMap(\.pr).first { BoardPRChip(pr: pr) }
                    if top.mixed {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).foregroundStyle(StudioColors.amber)
                            .help("More than one session in this worktree").accessibilityLabel("More than one session in this worktree")
                    }
                }
                .padding(.top, 10)
            }
            .padding(12)
        }
    }

    /// What it's doing, or why it's in this lane and since when.
    @ViewBuilder private func stateRow(_ top: BoardCard) -> some View {
        if top.isWorking {
            BoardLiveLine(state: top.state)
        } else {
            HStack(spacing: 7) {
                TaskDot(lane: card.lane, mine: false, failing: card.isFailing)
                Text(card.why).font(.studio(12, .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                BoardAgo(prefix: "", date: top.activity).foregroundStyle(StudioColors.muted).fixedSize()
            }
            .foregroundStyle(TaskDot.ink(card))
            .accessibilityElement(children: .combine)
        }
    }

    static func == (a: TaskCardView, b: TaskCardView) -> Bool {
        a.card == b.card && a.focused == b.focused && a.starting == b.starting && a.window === b.window
    }
}
