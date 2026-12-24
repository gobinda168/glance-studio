import AppKit
import Combine
import GlanceCore
import GlanceKit
import SwiftUI

/// Switch task (⌥⌘K in any Studio tab; the replica's `.tk-sw`): the tasks last in front, then what needs the user. ↩ goes to
/// the picked one, so ⌥⌘K ↩ is "back to the last task". The board's model runs while it is open.
@MainActor
final class TaskSwitcher: NSObject, NSWindowDelegate {
    private static var current: TaskSwitcher?
    private static let size = NSSize(width: 580, height: 460)

    private let panel: TaskSwitcherPanel
    private weak var parent: NSWindow?
    private let model = TaskSwitcherModel()

    static func toggle(over parent: NSWindow?) {
        if let current { return current.close() }
        guard StudioFeatures.shared.tasksOn else { return }
        // A session that linked, or a split that took the focus, since the tab came to the front.
        TaskSessions.shared.cameToFront(parent)
        let switcher = TaskSwitcher(parent: parent)
        current = switcher
        switcher.present()
    }

    private init(parent: NSWindow?) {
        self.parent = parent
        panel = TaskSwitcherPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the card draws its own
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onKey = { [weak self] in self?.key($0) ?? false }
        panel.contentView = NSHostingView(rootView: TaskSwitcherView(model: model) { [weak self] in self?.choose($0) })
    }

    private func present() {
        BoardModel.shared.start()
        let area = parent?.frame ?? NSScreen.main?.visibleFrame ?? .zero
        // A little above the middle, where a palette sits.
        panel.setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.midY - Self.size.height / 2 + area.height * 0.08))
        parent?.addChildWindow(panel, ordered: .above)
        panel.makeKeyAndOrderFront(nil)
    }

    private func close() {
        guard Self.current === self else { return }
        Self.current = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        BoardModel.shared.stop()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private func choose(_ card: TaskCard) {
        let parent = parent
        close()
        parent?.makeKey()
        TaskActions.go(card, from: parent)
    }

    private func key(_ event: NSEvent) -> Bool {
        // Mid-composition (an input method's marked text) the keys belong to the field.
        if let text = panel.firstResponder as? NSTextView, text.hasMarkedText() { return false }
        switch event.keyCode {
        case 125: model.move(1)
        case 126: model.move(-1)
        case 36, 76: if let card = model.picked { choose(card) }
        case 53: close()
        default: return false
        }
        return true
    }
}

/// Borderless, takes the keyboard for its field, and offers each key to the switcher first.
private final class TaskSwitcherPanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty, onKey?(event) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class TaskSwitcherModel: ObservableObject {
    struct Group: Identifiable {
        let title: String
        let cards: [TaskCard]
        var id: String { title }
    }

    @Published var query = "" { didSet { pick = 0 } }
    @Published private(set) var pick = 0
    @Published private(set) var tasks = BoardModel.shared.tasks
    @Published private(set) var ready = BoardModel.shared.tasksReady
    private var watches: [AnyCancellable] = []

    init() {
        watches = [BoardModel.shared.$tasks.sink { [weak self] in self?.tasks = $0 },
                   BoardModel.shared.$tasksReady.sink { [weak self] in self?.ready = $0 }]
    }

    /// Recent first, then the lanes; the Inbox and Done only when searched. The one in front now is left out.
    var groups: [Group] {
        let search = query.trimmingCharacters(in: .whitespaces)
        var left = TaskBoard.search(search, in: tasks).filter { $0.id != TaskSessions.shared.current && (!search.isEmpty || !$0.isFinished) }
        var groups: [Group] = []
        func take(_ title: String, _ cards: [TaskCard]) {
            guard !cards.isEmpty else { return }
            groups.append(Group(title: title, cards: cards))
            let ids = Set(cards.map(\.id))
            left.removeAll { ids.contains($0.id) }
        }
        if search.isEmpty {
            take("Recent", Array(TaskSessions.shared.recent.compactMap { key in left.first { $0.id == key && $0.lane != .done } }.prefix(4)))
        }
        for lane in search.isEmpty ? [TaskLane.needsYou, .working, .ready] : [.needsYou, .working, .ready, .inbox, .done] {
            take(lane.title, TaskBoard.ordered(left, in: lane))
        }
        return groups
    }

    var rows: [TaskCard] { groups.flatMap(\.cards) }
    var picked: TaskCard? {
        let rows = rows
        return rows.isEmpty ? nil : rows[min(pick, rows.count - 1)]
    }
    var inbox: Int { tasks.filter { $0.lane == .inbox }.count }

    func move(_ by: Int) {
        let count = rows.count
        guard count > 0 else { return }
        pick = (min(pick, count - 1) + by + count) % count
    }
}

private struct TaskSwitcherView: View {
    @ObservedObject var model: TaskSwitcherModel
    let choose: (TaskCard) -> Void
    @FocusState private var focused: Bool
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        let groups = model.groups
        let picked = model.picked?.id
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                StudioIcon(.search, size: 15).foregroundStyle(StudioColors.muted)
                TextField("Switch task", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.studio(15))
                    .foregroundStyle(StudioColors.ink)
                    .focused($focused)
                    .accessibilityLabel("Find a task")
                BoardKey("⌥⌘K")
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            Rectangle().fill(StudioColors.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(groups) { group in
                            Text(group.title)
                                .font(.studio(11, .semibold))
                                .foregroundStyle(StudioColors.muted)
                                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(group.cards) { card in
                                TaskSwitcherRow(card: card, picked: card.id == picked) { choose(card) }.id(card.id)
                            }
                        }
                        if groups.isEmpty, model.ready {
                            Text(model.query.isEmpty ? "No other task is open" : "No task matches “\(model.query)”")
                                .font(.studio(13)).foregroundStyle(StudioColors.muted)
                                .frame(maxWidth: .infinity).padding(.vertical, 28)
                        }
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
                .onChange(of: picked) { _, id in if let id { proxy.scrollTo(id) } }
            }
            .frame(maxHeight: 330)
            .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(StudioColors.line).frame(height: 1)
            HStack(spacing: 5) {
                BoardKey("↑"); BoardKey("↓"); Text("move")
                BoardKey("↩"); Text("switch")
                Spacer()
                if model.query.isEmpty, model.inbox > 0 { Text("\(model.inbox) in the Inbox, type to find one") }
            }
            .font(.studio(11.5))
            .foregroundStyle(StudioColors.muted)
            .padding(.horizontal, 16)
            .frame(height: 36)
        }
        .background(shape.fill(StudioColors.solid))
        .overlay(shape.strokeBorder(StudioColors.line3, lineWidth: 1))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .padding(20)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Switch task")
    }
}

private struct TaskSwitcherRow: View {
    let card: TaskCard
    let picked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                TaskDot(lane: card.lane, mine: card.top == nil, failing: card.isFailing)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title).font(.studio(13, .medium)).foregroundStyle(StudioColors.ink)
                    Text(card.left.map { "\($0.label): \($0.text)" } ?? card.why).font(.studio(11.5)).foregroundStyle(StudioColors.muted)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Text(card.lane == .working && card.top != nil ? "Working" : card.why)
                    .font(.studio(11.5, .medium)).foregroundStyle(TaskDot.ink(card)).lineLimit(1).frame(maxWidth: 140, alignment: .trailing)
                if let top = card.top { BoardSourceTag(place: top.place) }
                if let project = card.projectName {
                    Text(project).font(.studioMono(11)).foregroundStyle(StudioColors.muted).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 42)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(picked ? StudioColors.selection : hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(card.title), \(card.why)")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// File › Switch Task… (⌥⌘K), shown while tasks are on.
@MainActor
final class TaskSwitcherMenu: NSObject, NSMenuItemValidation {
    static let shared = TaskSwitcherMenu()
    private var watch: AnyCancellable?

    func install(in menu: NSMenu, at index: Int) {
        let item = NSMenuItem(title: "Switch Task…", action: #selector(toggle), keyEquivalent: "k")
        item.keyEquivalentModifierMask = [.command, .option]
        item.target = self
        menu.insertItem(item, at: min(index, menu.items.count))
        watch = StudioFeatures.shared.$enabled.sink { [weak item] in item?.isHidden = !StudioFeatures.tasksOn(in: $0) }
    }

    @objc func toggle() { TaskSwitcher.toggle(over: NSApp.keyWindow) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { StudioFeatures.shared.tasksOn }
}
