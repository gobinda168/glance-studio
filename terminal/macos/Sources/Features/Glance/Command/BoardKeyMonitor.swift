import AppKit
import GlanceCore

/// The board's keys (the legend's j k n r 1-4 and ↵), as a local monitor that lives only while the board is on screen.
/// A key moves the selection, opens a card or opens its reply box: none sends anything to a terminal.
@MainActor
final class BoardKeyMonitor: ObservableObject {
    nonisolated(unsafe) private var token: Any?
    private weak var window: NSWindow?
    /// The last key typed in the peek's field, or right after it went.
    private var typedAt: Date?

    func start(window: NSWindow?) {
        self.window = window
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? false } ? nil : event
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    deinit { if let token { NSEvent.removeMonitor(token) } }

    /// Only with this tab in front, no modifiers, and the board itself holding the keyboard (`BoardKeys.command`).
    private func handle(_ event: NSEvent) -> Bool {
        guard let window else { return false }
        let model = BoardModel.shared
        let boardIsKey = event.window === window && window.isKeyWindow
        // The card with the reply box left the board or can't take a reply now. This key isn't a command either.
        if StudioFeatures.shared.tasksOn { return handleTasks(event, in: window, boardIsKey: boardIsKey) }
        if boardIsKey, let open = model.reply, !model.visible.contains(where: { $0.id == open && BoardActions.canReply($0) }) {
            model.reply = nil
            return false
        }
        let context = BoardKeys.Context(boardIsKey: boardIsKey,
                                        plain: event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                                        focus: focus(in: window), replyOpen: model.reply != nil,
                                        fullKeyboardAccess: NSApp.isFullKeyboardAccessEnabled)
        guard let command = BoardKeys.command(characters: event.charactersIgnoringModifiers, keyCode: event.keyCode, in: context) else {
            return false
        }
        let selected = model.visible.first { $0.id == model.selection }
        switch command {
        case .move(let action):
            model.selection = BoardKeys.selection(for: action, current: model.selection, cards: model.visible)
        case .open:
            guard let selected else { return false }
            BoardActions.open(selected, from: window)
        case .startReply:
            guard let selected, BoardActions.canReply(selected) else { return false }
            model.reply = selected.id
        case .closeReply:
            model.reply = nil
        }
        return true
    }

    /// The tasks board's keys. The peek goes where the selection goes, and a reply is typed in its field.
    private func handleTasks(_ event: NSEvent, in window: NSWindow, boardIsKey: Bool) -> Bool {
        let model = BoardModel.shared
        // Catch me up covers the board: its keys rest.
        if CatchMeUp.shared.isOpen {
            guard boardIsKey, event.keyCode == 53, focus(in: window) == .page else { return false }
            CatchMeUp.shared.close()
            return true
        }
        let focus = self.focus(in: window)
        if boardIsKey, focus == .replyBox {
            typedAt = event.keyCode == 53 ? nil : Date()
        } else if boardIsKey, focus == .page, TaskKeys.isStillTyping(keyCode: event.keyCode, sinceLastKey: typedAt.map { Date().timeIntervalSince($0) }) {
            typedAt = Date()
            return false
        }
        // An input method's half-typed word: Esc and ↵ are its own.
        if let text = window.firstResponder as? NSTextView, text.hasMarkedText() { return false }
        let context = BoardKeys.Context(boardIsKey: boardIsKey,
                                        plain: event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                                        focus: focus, replyOpen: model.peekField,
                                        fullKeyboardAccess: NSApp.isFullKeyboardAccessEnabled)
        guard let command = TaskKeys.command(characters: event.charactersIgnoringModifiers, keyCode: event.keyCode, in: context) else {
            return false
        }
        if model.page == .map, let done = handleMap(command) { return done }
        let cards = model.visibleTasks
        let selected = cards.first { $0.id == model.selection }
        switch command {
        case .move(let action):
            if action == .lane(TaskLane.allCases.count - 1) { model.doneOpen = true }
            // Inbox is folded beside a peek: 1 unfolds it, as a click on its strip does.
            if action == .lane(0) { model.show(peek: nil) }
            model.selection = TaskKeys.selection(for: action, current: model.selection, cards: cards, doneOpen: model.doneOpen,
                                                 finishedOpen: model.finishedOpen, peeking: model.peek != nil)
            follow(cards)
        case .toggleDone:
            model.doneOpen.toggle()
            if model.doneOpen {
                model.selection = TaskBoard.ordered(cards, in: .done).first?.id ?? model.selection
                follow(cards)
            } else if selected?.lane == .done {
                model.selection = nil
                model.show(peek: nil)
            }
        case .open:
            guard let selected else { return false }
            TaskActions.peek(selected)
        case .leave:
            // What is on show, which can be another of the card's sessions.
            if let peeked = model.peeked { TaskActions.leave(peeked.session, of: peeked.card, from: window) }
            else if let selected, let top = selected.top { TaskActions.leave(top, of: selected, from: window) }
            else { return false }
        case .startReply:
            guard model.peek != nil || selected?.top != nil else { return false }
            if model.peek == nil, let selected { TaskActions.peek(selected) }
            model.peekField = true
        case .done:
            guard let selected, TaskActions.canTick(selected) else { return false }
            let order = TaskKeys.order(cards, doneOpen: model.doneOpen, finishedOpen: model.finishedOpen).map(\.id)
            let at = order.firstIndex(of: selected.id) ?? 0
            model.selection = order.indices.contains(at + 1) ? order[at + 1] : at > 0 ? order[at - 1] : nil
            follow(cards)
            TaskActions.tick(selected)
        case .map:
            model.page = model.page == .map ? .board : .map
        case .close:
            switch TaskKeys.closing(starting: model.starting != nil, field: model.peekField || model.replyHasKeyboard,
                                      asking: !model.asking.isEmpty, peeking: model.peek != nil || model.branch != nil) {
            case .start: model.starting = nil
            case .field: model.peekField = false
            case .asking: model.asking = []
            case .peek: model.show(peek: nil)
            case nil: return false
            }
            window.makeFirstResponder(nil)
        }
        return true
    }

    /// The Map's own keys; nil for one that means the same as on the board. None deletes anything.
    private func handleMap(_ command: TaskKeys.Command) -> Bool? {
        let model = BoardModel.shared, rows = model.shownBranches
        let selected = rows.first { $0.path == model.branchSelection }
        switch command {
        case .move(.nextNeedingYou):
            model.page = .board
            return nil
        case .move(let action):
            guard let path = BranchMap.step(action, from: model.branchSelection, in: rows), path != model.branchSelection else { return true }
            let peeking = model.peek != nil || model.branch != nil
            model.branchSelection = path
            if peeking, let row = rows.first(where: { $0.path == path }) { model.show(branch: row) }
            return true
        case .open:
            guard let selected else { return false }
            model.show(branch: selected)
            return true
        case .leave, .startReply:
            if model.peek == nil, let selected, model.card(of: selected) != nil { model.show(branch: selected) }
            return model.peek == nil ? true : nil
        // They act on cards, and none is on show.
        case .done, .toggleDone: return true
        case .close, .map: return nil
        }
    }

    /// An open peek goes where the selection went; a card with nothing to show closes it.
    private func follow(_ cards: [TaskCard]) {
        let model = BoardModel.shared
        guard let peek = model.peek, peek.card != model.selection else { return }
        let card = cards.first { $0.id == model.selection }
        model.show(peek: card?.top.map { Peek.Target(card: card!.id, session: $0.id) })
    }

    /// The board has the keyboard only with nothing focused in the tab: the window or its root view as first responder.
    /// Anything deeper (the Glance pane's web view, a terminal surface, the side bar's list, another field) is someone
    /// else's, by not being on this short list rather than by being named.
    private func focus(in window: NSWindow) -> BoardKeys.Focus {
        let responder = window.firstResponder
        if responder === window || responder === window.contentView { return .page }
        if responder is NSText, BoardModel.shared.replyHasKeyboard { return .replyBox }
        return .elsewhere
    }
}
