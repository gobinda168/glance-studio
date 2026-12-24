import GlanceCore
import GlanceKit
import SwiftUI

/// Catch me up in the board's place (the replica's `catchup.js`): what needs the user, then the loose sessions sorted into
/// tasks. Three lines and one row a group; the rest on a click.
struct CatchMeUpPage: View {
    @ObservedObject var model: BoardModel
    let window: NSWindow?
    @ObservedObject private var catchUp = CatchMeUp.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    CatchMeUpBrief(model: model, titleSize: 19) { catchUp.show($0, from: window) }
                    tidy.padding(.top, 36)
                }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 32).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Catch me up").font(.studio(19, .bold)).foregroundStyle(StudioColors.ink)
                .accessibilityAddTraits(.isHeader)
            if case .ready(let proposal) = catchUp.state {
                TimelineView(.everyMinute) { context in
                    Text(age(context.date.timeIntervalSince(proposal.at)))
                        .font(.studio(12)).foregroundStyle(StudioColors.muted)
                }
                .help("From the title, project, branch and last status, reply or question of \(proposal.read) \(proposal.read == 1 ? "session" : "sessions"). No code was read.")
            }
            Spacer(minLength: 16)
            if case .ready = catchUp.state {
                StudioButton(title: "Again", icon: .refresh, style: .quiet) { catchUp.ask() }.help(CatchMeUp.tooltip)
            }
            BoardCardAction(icon: .close, title: "Close (Esc)", revealed: true) { catchUp.close() }
        }
        .lineLimit(1)
        .padding(.leading, 28).padding(.trailing, 20)
        .frame(height: 64)
        .overlay(alignment: .bottom) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
    }

    @ViewBuilder private var tidy: some View {
        switch catchUp.state {
        case .idle: EmptyView()
        case .running: if model.tasksReady { CatchMeUpWait() }
        case .failed(let why): CatchMeUpFailure(why: why)
        case .ready(let proposal):
            let groups = catchUp.groups, total = groups.reduce(0) { $0 + $1.picks.count }
            VStack(alignment: .leading, spacing: 0) {
                if groups.isEmpty {
                    Text("Nothing to sort").font(.studio(13)).foregroundStyle(StudioColors.muted)
                } else {
                    Text("Tidy up \(total) loose \(total == 1 ? "session" : "sessions")")
                        .font(.studio(15, .bold)).foregroundStyle(StudioColors.ink)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 8)
                    ForEach(groups) { group in
                        SortGroupRow(group: group, off: catchUp.off, open: catchUp.openGroup == group.id)
                    }
                    footer
                }
                if proposal.leftOut > 0 {
                    Text("\(proposal.leftOut) older \(proposal.leftOut == 1 ? "session was" : "sessions were") left out.")
                        .font(.studio(12)).foregroundStyle(StudioColors.muted).padding(.top, 12)
                }
            }
        }
    }

    private var footer: some View {
        let count = catchUp.chosen.reduce(0) { $0 + $1.picks.count }, readable = TaskStore.shared.isReadable
        return VStack(alignment: .leading, spacing: 10) {
            // After half a Sort only its Undo: another one would lose it.
            if catchUp.problem == nil { HStack(spacing: 14) {
                StudioButton(title: "Sort \(count) \(count == 1 ? "session" : "sessions")", style: .primary, enabled: count > 0 && readable) { catchUp.sort() }
                Text(readable ? "They stay open. You can undo it." : "tasks.json can't be read, so nothing can be sorted.")
                    .font(.studio(12)).foregroundStyle(readable ? StudioColors.muted : StudioColors.danger)
            } }
            if let problem = catchUp.problem {
                HStack(spacing: 10) {
                    Text(problem.text).font(.studio(12)).foregroundStyle(StudioColors.danger).fixedSize(horizontal: false, vertical: true)
                    StudioButton(title: problem.undo == nil ? "OK" : "Undo", height: 26) { catchUp.undoHalf() }
                }
            }
        }
        .padding(.top, 16)
    }

    private func age(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        return minutes < 1 ? "Just now" : minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) h ago"
    }
}

/// How many need the user, the first three, and one line for the rest: the board's own words, so they show at once. On the
/// page and beside the pet.
struct CatchMeUpBrief: View {
    @ObservedObject var model: BoardModel
    var titleSize: CGFloat = 15
    /// Where there is no room for a long list: what Show more does instead of unfolding.
    var more: (() -> Void)?
    let open: (NeedsYouItem) -> Void
    @ObservedObject private var catchUp = CatchMeUp.shared

    var body: some View {
        let queue = model.queue, unfolded = catchUp.showsAll && more == nil, shown = unfolded ? queue : Array(queue.prefix(3))
        VStack(alignment: .leading, spacing: 0) {
            Text(!model.tasksReady && queue.isEmpty ? "Reading your sessions" : queue.isEmpty ? "Nothing needs you" : "\(queue.count) \(queue.count == 1 ? "needs" : "need") you")
                .font(.studio(titleSize, .bold)).foregroundStyle(StudioColors.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 8)
            ForEach(shown) { item in BriefLine(item: item) { open(item) } }
            if queue.count > 3 {
                QuietLink(title: unfolded ? "Show fewer" : "Show \(queue.count - 3) more") { if let more { more() } else { catchUp.showsAll.toggle() } }
                    .padding(.leading, -8).padding(.top, 4)
            }
            if let rest { Text(rest).font(.studio(12.5)).foregroundStyle(StudioColors.muted).padding(.top, 10) }
        }
    }

    private var rest: String? {
        let working = model.tasks.filter { $0.lane == .working && $0.top != nil }.count, ready = model.tasks.filter { $0.lane == .ready }.count
        let parts = [working > 0 ? "\(working) moving on \(working == 1 ? "its" : "their") own" : nil, ready > 0 ? "\(ready) finished or ready to review" : nil]
        return parts.contains { $0 != nil } ? parts.compactMap { $0 }.joined(separator: ", ") : nil
    }
}

private struct BriefLine: View {
    let item: NeedsYouItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let text = item.line(asking: item.prompt.map(BoardModel.promptTitle))
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.isOneOfSeveral ? "\(item.title): \(item.session.title)" : item.title).font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink)
                Text(text).font(.studio(12.5)).foregroundStyle(StudioColors.body)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(text)
        .padding(.horizontal, -12)
    }
}

struct CatchMeUpWait: View {
    var body: some View {
        HStack(spacing: 10) {
            Spinner(size: 14)
            Text("Claude is going through your sessions").font(.studio(13)).foregroundStyle(StudioColors.body)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CatchMeUpFailure: View {
    let why: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(why).font(.studio(12.5)).foregroundStyle(StudioColors.danger).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            StudioButton(title: "Try again", icon: .refresh) { CatchMeUp.shared.ask() }.help(CatchMeUp.tooltip)
        }
    }
}

private struct QuietLink: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.studio(12.5, .medium)).foregroundStyle(hovering ? StudioColors.ink : StudioColors.muted)
                .padding(.horizontal, 8).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// One proposed task: ticked or not as a whole, its sessions with their clearer names behind a click.
private struct SortGroupRow: View {
    let group: SessionSort.Group
    let off: Set<String>
    let open: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ids = group.picks.map(\.id), on = ids.filter { !off.contains($0) }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                TickBox(mark: on == ids.count ? .on : on == 0 ? .off : .some, label: group.title) { CatchMeUp.shared.toggle(ids) }
                Button { CatchMeUp.shared.openGroup = open ? nil : group.id } label: {
                    HStack(spacing: 8) {
                        Text(group.title).font(.studio(13.5, .medium)).foregroundStyle(StudioColors.ink)
                        Text(count).font(.studio(12.5)).foregroundStyle(StudioColors.muted).layoutPriority(1)
                        Spacer(minLength: 0)
                        StudioIcon(.chevronRight, size: 12).foregroundStyle(StudioColors.muted)
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: open)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityValue(open ? "Shown" : "Folded")
            }
            if open {
                ForEach(group.picks) { pick in
                    HStack(spacing: 4) {
                        TickBox(mark: off.contains(pick.id) ? .off : .on, label: pick.name) { CatchMeUp.shared.toggle([pick.id]) }
                        HStack(spacing: 10) {
                            Text(pick.name).font(.studio(12.5)).foregroundStyle(StudioColors.ink).layoutPriority(1)
                            Text(pick.isCopy ? "Looks like a copy" : pick.name == pick.was ? "" : "was “\(pick.was)”")
                                .font(.studio(12)).foregroundStyle(pick.isCopy ? StudioColors.amber : StudioColors.muted)
                        }
                        .lineLimit(1)
                        .opacity(off.contains(pick.id) ? 0.5 : 1)
                        .help(pick.was)
                    }
                    .frame(minHeight: 30)
                    .padding(.leading, 28)
                }
                .padding(.bottom, 2)
            }
        }
    }

    private var count: String {
        let count = "\(group.picks.count) \(group.picks.count == 1 ? "session" : "sessions")"
        return switch group.goal {
        case .new: count
        case .task: count + ", into your task"
        case .finished: count + ", to Done"
        }
    }
}

private struct TickBox: View {
    enum Mark { case on, some, off }
    let mark: Mark
    let label: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        Button(action: action) {
            shape.fill(mark == .off ? .clear : StudioColors.coral)
                .overlay { if mark == .off { shape.strokeBorder(StudioColors.line3, lineWidth: 1.5) } }
                .overlay {
                    switch mark {
                    case .on: StudioIcon(.check, size: 11, weight: 2.4).foregroundStyle(StudioColors.onCoral)
                    case .some: Capsule().fill(StudioColors.onCoral).frame(width: 8, height: 2)
                    case .off: EmptyView()
                    }
                }
                .frame(width: 16, height: 16)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, -6)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(mark == .on ? "Ticked" : mark == .off ? "Not ticked" : "Partly ticked")
    }
}
