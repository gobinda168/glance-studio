import GlanceCore
import GlanceKit
import SwiftUI

/// The Command board with tasks (spec 2026-12-23-tasks-board-design.md §1; the replica's `command.js`): Inbox, Needs you,
/// Working, Ready, and Done folded to a strip, with the peeked session beside them. Shown by `CommandPage` in
/// place of the sessions board.
struct TaskBoardPage: View {
    @ObservedObject var model: BoardModel
    @ObservedObject private var suggestions = SuggestionStore.shared
    let window: NSWindow?

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { page in
                // A narrow window shows one of the two: Esc brings the board back.
                let beside = page.size.width >= PeekView.width + 320
                let row = model.branchRow, peeking = model.peeked != nil || row != nil
                HStack(spacing: 0) {
                    if !peeking || beside {
                        let size = CGSize(width: page.size.width - (peeking ? PeekView.width : 0), height: page.size.height)
                        if model.page == .map { BranchMapView(model: model, window: window, width: size.width) } else { lanes(size) }
                    }
                    if let facts = model.peeked { PeekView(facts: facts, window: window).frame(width: beside ? PeekView.width : page.size.width) }
                    else if let row { BranchPeekView(row: row, window: window).frame(width: beside ? PeekView.width : page.size.width) }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast { BoardToastView(toast: toast).padding(.bottom, 16).id(toast.id) }
        }
    }

    private func lanes(_ size: CGSize) -> some View {
        let peeking = model.peeked != nil, gap: CGFloat = peeking ? 10 : 12
        let folded = (model.doneOpen ? 0 : 1) + (peeking ? 1 : 0), open = TaskLane.allCases.count - folded
        // The board scrolls sideways before it squeezes.
        let least = CGFloat(open) * (peeking ? 172 : 230) + CGFloat(folded) * 44 + 4 * gap
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: gap) {
                ForEach(TaskLane.allCases, id: \.self) { lane in
                    let cards = TaskBoard.ordered(model.visibleTasks, in: lane)
                    if lane == .done, !model.doneOpen {
                        LaneStrip(title: "Done", count: cards.count, help: "Show Done (5)") { model.doneOpen = true }
                    } else if lane == .inbox, peeking {
                        LaneStrip(title: "Inbox", count: cards.count, help: "Show Inbox (1)") { model.show(peek: nil) }
                    } else {
                        TaskLaneView(lane: lane, cards: cards, suggested: lane == .inbox ? suggested : [], selection: model.selection, starting: model.starting, window: window,
                                     ready: model.tasksReady, finishedOpen: model.finishedOpen)
                    }
                }
            }
            .frame(width: max(size.width - 40, least), height: max(0, size.height - 16), alignment: .top)
            .padding(.horizontal, 20).padding(.top, 16)
        }
    }

    /// Claude's suggestions in the project on show.
    private var suggested: [TaskSuggestion] {
        suggestions.list.items.filter { one in model.filter == nil || (one.project.map(TaskBoard.name) ?? TaskBoard.noProject) == model.filter }
    }

    private var header: some View {
        let notice = model.notice ?? (TaskStore.shared.isReadable ? nil : "tasks.json can't be read. It's left as it is, and changes here last until Studio quits.")
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Command")
                    .font(.studio(19, .bold))
                    .foregroundStyle(StudioColors.ink)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
                if let notice {
                    Text(notice).font(.studio(12, .medium)).foregroundStyle(StudioColors.danger).lineLimit(2).help(notice)
                } else if model.tasksReady {
                    HStack(spacing: 6) {
                        sessions
                        MapNumbers(model: model)
                    }
                } else {
                    Text(" ").font(.studio(12))
                }
            }
            .task(id: model.notice) {
                guard let shown = model.notice else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled, model.notice == shown { model.notice = nil }
            }
            Spacer(minLength: 16)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { pages; catchMeUp; newTask }
                HStack(spacing: 4) { pages; catchMeUp; BoardCardAction(icon: .plus, title: "New task (⌃⌥N)", revealed: true) { QuickNotePanel.shared.showTask() } }
            }
            .layoutPriority(1)
        }
        .padding(.top, 20).padding(.horizontal, 28).padding(.bottom, 16)
        .overlay(alignment: .bottom) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
    }

    private var sessions: some View {
        let lanes = model.lanes, total = lanes.values.reduce(0, +)
        return HStack(spacing: 8) {
            if total > 0 {
                HStack(spacing: 2) {
                    ForEach([TaskLane.needsYou, .working, .ready], id: \.self) { lane in
                        if let count = lanes[lane] {
                            RoundedRectangle(cornerRadius: 2).fill(TaskDot.ink(lane, failing: false)).frame(width: (56 - 2 * CGFloat(lanes.count - 1)) * CGFloat(count) / CGFloat(total))
                        }
                    }
                }
                .frame(width: 56, height: 6, alignment: .leading)
                .help("\(lanes[.needsYou] ?? 0) need you, \(lanes[.working] ?? 0) working, \(lanes[.ready] ?? 0) ready")
                .accessibilityHidden(true)
            }
            Text("\(total)").font(.studioMono(12, .semibold)).foregroundStyle(StudioColors.ink)
            Text((total == 1 ? "session" : "sessions") + (model.filter.map { " · " + ($0 == TaskBoard.noProject ? "No project" : $0) } ?? ""))
        }
        .font(.studio(12)).foregroundStyle(StudioColors.muted).lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(total) sessions: \(lanes[.needsYou] ?? 0) need you, \(lanes[.working] ?? 0) working, \(lanes[.ready] ?? 0) ready")
    }

    private var pages: some View {
        SegmentedTabs(items: [SegmentItem(value: BoardModel.Page.board, title: "Board", count: nil), SegmentItem(value: .map, title: "Map", count: nil)],
                      selection: $model.page)
            .help("Map: every branch (m)")
    }
    private var catchMeUp: some View {
        StudioButton(title: "Catch me up", style: .quiet) { CatchMeUp.shared.open(from: window) }.help(CatchMeUp.tooltip)
    }
    private var newTask: some View {
        StudioButton(title: "New task", icon: .plus, hint: "⌃⌥N", style: .primary) { QuickNotePanel.shared.showTask() }
    }
}

/// The header's numbers that open the Map on their rows; a second click shows everything again. A zero isn't shown.
private struct MapNumbers: View {
    @ObservedObject var model: BoardModel
    @ObservedObject private var sizes = WorktreeSizes.shared

    var body: some View {
        let agents = model.agents.count, servers = model.servers.count, safe = model.safeBranches
        if agents > 0 { MapNumber(filter: .agents, count: agents, words: agents == 1 ? "agent" : "agents", on: model.shows == .agents, help: "Show where they work") }
        if servers > 0 { MapNumber(filter: .servers, count: servers, words: servers == 1 ? "server" : "servers", on: model.shows == .servers, help: "Show where they run") }
        if !safe.isEmpty {
            MapNumber(filter: .safe, count: safe.count, words: "safe to delete" + (sizes.total(safe).map { ", \($0)" } ?? ""), on: model.shows == .safe,
                      help: "Merged, with nothing uncommitted, no open session and no server")
        }
    }
}

private struct MapNumber: View {
    let filter: BoardModel.MapFilter
    let count: Int
    let words: String
    let on: Bool
    let help: String
    @State private var hovering = false

    var body: some View {
        Button {
            let model = BoardModel.shared
            model.page = .map
            model.shows = on ? nil : filter
        } label: {
            HStack(spacing: 5) {
                Text("\(count)").font(.studioMono(12, .semibold)).foregroundStyle(StudioColors.ink)
                Text(words).font(.studio(12)).foregroundStyle(hovering || on ? StudioColors.ink : StudioColors.muted)
            }
            .lineLimit(1)
            .padding(.horizontal, 6).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? StudioColors.selection : hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(on ? "Show every branch" : help)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

// MARK: Lanes

private struct TaskLaneView: View {
    let lane: TaskLane
    let cards: [TaskCard]
    var suggested: [TaskSuggestion] = []
    let selection: String?
    let starting: String?
    let window: NSWindow?
    let ready: Bool
    let finishedOpen: Bool

    var body: some View {
        let finished = cards.filter(\.isFinished)
        let shown = cards.filter { !$0.isFinished }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TaskDot(lane: lane, mine: false, failing: false)
                Text(lane.title).font(.studio(12.5, .semibold)).foregroundStyle(StudioColors.ink)
                Spacer(minLength: 0)
                Text("\(shown.count)").font(.studioMono(11.5, .medium)).foregroundStyle(StudioColors.muted)
                if lane == .done {
                    BoardCardAction(icon: .chevronRight, title: "Fold Done (5)", revealed: true) { BoardModel.shared.doneOpen = false }
                }
            }
            .padding(.horizontal, 4)
            .frame(height: 40)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(lane.title), \(shown.count)")
            .accessibilityAddTraits(.isHeader)
            if lane == .inbox { AddTaskField().padding(.bottom, 8) }
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 8) {
                        if !suggested.isEmpty { SuggestedInbox(list: suggested, window: window) }
                        ForEach(shown) { card in view(card) }
                        if shown.isEmpty && suggested.isEmpty && ready {
                            Text(empty)
                                .font(.studio(12))
                                .foregroundStyle(StudioColors.muted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 8).padding(.vertical, 16)
                        }
                        if !finished.isEmpty {
                            FinishedToggle(cards: finished, open: finishedOpen)
                            if finishedOpen { ForEach(finished) { card in view(card) } }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .onChange(of: selection) { _, id in scroll(proxy, to: id) }
                // A task just made arrives after it was selected. Out of sight, its Start box wouldn't open.
                .onChange(of: shown.map(\.id)) { if let starting { scroll(proxy, to: starting) } }
                .onAppear { scroll(proxy, to: selection) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            Rectangle().fill(lane == .needsYou ? StudioColors.amber.opacity(0.55) : StudioColors.line).frame(height: 1)
        }
    }

    private func view(_ card: TaskCard) -> some View {
        TaskCardView(card: card, focused: selection == card.id, starting: starting == card.id, window: window).equatable()
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: String?) {
        if let id, cards.contains(where: { $0.id == id }) { proxy.scrollTo(id) }
    }

    private var empty: String {
        switch lane {
        case .inbox: "Nothing waiting to start"
        case .needsYou: "Nothing needs you"
        case .working: "Nothing running"
        case .ready: "Nothing to review"
        case .done: "Nothing done yet"
        }
    }
}

/// Claude app sessions that are answered and over, folded under what is to review.
private struct FinishedToggle: View {
    let cards: [TaskCard]
    let open: Bool

    var body: some View {
        HStack(spacing: 4) {
            fold
            StudioButton(title: "Clear all", style: .quiet, enabled: TaskStore.shared.isReadable, height: 26) { CatchMeUp.shared.clear(cards) }
                .help("Moves them to Done. You can undo it.")
        }
    }

    private var fold: some View {
        Button {
            let model = BoardModel.shared
            model.finishedOpen.toggle()
            // Out of sight, it mustn't take the board's keys.
            if !model.finishedOpen, model.tasks.contains(where: { $0.id == model.selection && $0.isFinished }) { model.selection = nil }
        } label: {
            HStack(spacing: 6) {
                StudioIcon(open ? .chevronDown : .chevronRight, size: 12)
                Text("Finished").font(.studio(12, .medium))
                Text("\(cards.count)").font(.studioMono(11.5))
                Spacer(minLength: 0)
            }
            .foregroundStyle(StudioColors.muted)
            .padding(.horizontal, 6)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Finished, \(cards.count)")
        .accessibilityValue(open ? "Shown" : "Folded")
    }
}

/// Inbox's own field: ↩ adds and stays, for the next one.
private struct AddTaskField: View {
    @State private var text = BoardModel.shared.newTask
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            StudioIcon(.plus, size: 13).foregroundStyle(StudioColors.muted)
            TextField("Add a task", text: $text)
                .textFieldStyle(.plain)
                .font(.studio(13))
                .foregroundStyle(StudioColors.ink)
                .focused($focused)
                .onSubmit(add)
                .onExitCommand { focused = false }
                .onChange(of: text) { BoardModel.shared.newTask = text }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioColors.field))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focused ? StudioColors.coral : .clear, lineWidth: 1))
    }

    private func add() {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            let id = try TaskActions.capture(text, project: TaskActions.filteredProject(), source: nil)
            BoardModel.shared.selection = id?.uuidString
            text = ""
        } catch {
            BoardModel.shared.notice = "Couldn't save the task: \(error.localizedDescription)"
        }
        DispatchQueue.main.async { focused = true }
    }
}

/// A folded lane (Done, and Inbox beside a peek): its count over its name, turned.
private struct LaneStrip: View {
    let title: String
    let count: Int
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Text("\(count)").font(.studioMono(11.5, .medium))
                Text(title).font(.studio(12.5, .semibold)).fixedSize().rotationEffect(.degrees(90)).frame(width: 20, height: 40)
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? StudioColors.ink : StudioColors.muted)
            .padding(.top, 12)
            .frame(width: 44)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(hovering ? StudioColors.hover : StudioColors.line2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.bottom, 12)
        .help(help)
        .accessibilityLabel("Show \(title), \(count)")
    }
}

private struct BoardToastView: View {
    let toast: BoardToast

    var body: some View {
        HStack(spacing: 12) {
            Text(toast.text).font(.studio(12.5, .medium)).foregroundStyle(StudioColors.ink).lineLimit(1)
            if let undo = toast.undo {
                StudioButton(title: "Undo", style: .quiet, height: 26) {
                    undo()
                    BoardModel.shared.toast = nil
                }
            }
        }
        .padding(.leading, 16).padding(.trailing, toast.undo == nil ? 16 : 6)
        .frame(minHeight: 38)
        .frame(maxWidth: 420)
        .fixedSize(horizontal: true, vertical: true)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.solid))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(StudioColors.line3, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
        .task {
            try? await Task.sleep(for: .seconds(toast.seconds))
            if !Task.isCancelled, BoardModel.shared.toast?.id == toast.id { BoardModel.shared.toast = nil }
        }
    }
}

/// A lane's mark; its shape tells it from the others: a ring waits, a dot works or is ready, a square failed, a dash rests.
struct TaskDot: View {
    let lane: TaskLane
    /// Working, but by the user: no Claude on it.
    let mine: Bool
    let failing: Bool

    var body: some View {
        Group {
            switch lane {
            case .needsYou where failing: RoundedRectangle(cornerRadius: 2).fill(StudioColors.danger).frame(width: 7, height: 7)
            case .needsYou: Circle().strokeBorder(StudioColors.amber, lineWidth: 2).frame(width: 7, height: 7)
            case .working where mine: Circle().strokeBorder(StudioColors.tealInk, lineWidth: 1.5).frame(width: 7, height: 7)
            case .working: Circle().fill(StudioColors.tealInk).frame(width: 7, height: 7)
            case .ready: Circle().fill(StudioColors.ok).frame(width: 7, height: 7)
            case .inbox: Circle().strokeBorder(StudioColors.muted, lineWidth: 1.5).frame(width: 7, height: 7)
            case .done: Capsule().fill(StudioColors.muted).frame(width: 7, height: 3)
            }
        }
        .frame(width: 8, height: 8)
        .accessibilityHidden(true)
    }

    static func ink(_ card: TaskCard) -> Color { ink(card.lane, failing: card.isFailing) }

    static func ink(_ lane: TaskLane, failing: Bool) -> Color {
        switch lane {
        case .needsYou: failing ? StudioColors.danger : StudioColors.amber
        case .working: StudioColors.tealInk
        case .ready: StudioColors.ok
        case .inbox, .done: StudioColors.muted
        }
    }
}
