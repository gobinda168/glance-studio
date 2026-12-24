import AppKit
import Combine
import GlanceCore
import GlanceKit

/// Ties Claude's sessions to tasks while the app runs, board or no board: a started session joins its task once its hook
/// links the tab, a `/clear` in a task's tab keeps the task, and the tasks last in front are remembered for the switcher.
/// Nothing here starts Claude except `start`, which only the Start box calls.
@MainActor
final class TaskSessions {
    static let shared = TaskSessions()

    /// A first message typed in a Start box, by task: kept until its session has really begun.
    var drafts: [UUID: String] = [:]
    private var pending: [UUID: (task: UUID, file: URL)] = [:]
    /// The session last linked to each split.
    private var links: [UUID: String] = [:]
    private var observers: [NSObjectProtocol] = []

    private static let recentKey = "glance.tasks.recent"
    /// Task cards by key, the last in front first.
    private(set) var recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
    /// The card whose session is in the front tab.
    private(set) var current: String?

    private init() {}

    /// Runs while `Feature.tasks` is on.
    func sync() {
        let on = StudioFeatures.shared.tasksOn
        guard on == observers.isEmpty else { return }
        guard on else {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            TaskStore.shared.stopFollowing()
            return
        }
        TaskStore.shared.follow(CaptureStore.shared.$todos)
        for link in GlanceTerminalHost.shared.allSessionLinks() { links[link.surface] = link.sessionID }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .glanceSessionLinksChanged, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { TaskSessions.shared.linksChanged() }
            },
            center.addObserver(forName: TabSidebarModel.cameToFrontNotification, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated { TaskSessions.shared.cameToFront(window) }
            },
        ]
    }

    private func linksChanged() {
        for link in GlanceTerminalHost.shared.allSessionLinks() {
            let before = links.updateValue(link.sessionID, forKey: link.surface)
            if let start = pending.removeValue(forKey: link.surface) {
                try? FileManager.default.removeItem(at: start.file)
                drafts[start.task] = nil
                TaskStore.shared.attach(link.sessionID, to: start.task)
                if CaptureStore.shared.todo(start.task)?.status == .todo { CaptureStore.shared.setStatus(start.task, .doing) }
                visited(start.task.uuidString)
            } else if let before, before != link.sessionID, link.source == "clear" {
                TaskStore.shared.carry(from: before, to: link.sessionID)
            }
        }
    }

    // MARK: Start

    /// Opens a tab in `folder` with `message` as Claude's first message, through a file only this user can read. False when
    /// the tab couldn't open.
    func start(task: UUID, message: String, folder: String, beside window: NSWindow?) -> Bool {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("glance-start-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: Data(message.utf8), attributes: [.posixPermissions: 0o600]) else { return false }
        guard let surface = SessionInput.startSession(folder: folder, messageFile: file.path, beside: window) else {
            try? FileManager.default.removeItem(at: file)
            return false
        }
        pending[surface] = (task, file)
        // Claude not starting (not installed, not signed in) shows only in that tab: say so here, and keep the text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.pending[surface] != nil else { return }
            BoardModel.shared.notice = "Claude hasn't started in the new tab yet. Your message is kept in the Start box."
        }
        // The shell has read it long before this; a session that links later still joins its task.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { try? FileManager.default.removeItem(at: file) }
        return true
    }

    // MARK: Recent

    func cameToFront(_ window: NSWindow?) {
        current = nil
        guard let controller = window?.windowController as? BaseTerminalController,
              let surface = controller.focusedSurface?.id ?? controller.surfaceTree.first(where: { _ in true })?.id,
              let session = GlanceTerminalHost.shared.sessionLink(for: surface)?.sessionID else { return }
        let key = TaskStore.shared.task(of: session)?.uuidString ?? TaskCard.key(session: session)
        current = key
        visited(key)
    }

    func visited(_ key: String) {
        guard recent.first != key else { return }
        recent = Array(([key] + recent.filter { $0 != key }).prefix(12))
        UserDefaults.standard.set(recent, forKey: Self.recentKey)
    }
}

/// What the board's cards, its keys and the switcher do to a task.
@MainActor
enum TaskActions {
    /// A card's click and ↵: its session beside the board, and the same card again closes it. No session opens its Start box.
    static func peek(_ card: TaskCard) {
        let model = BoardModel.shared
        model.selection = card.id
        if let top = card.top {
            model.show(peek: model.peek?.card == card.id ? nil : Peek.Target(card: card.id, session: top.id))
        } else if card.lane != .done {
            model.starting = model.starting == card.id ? nil : card.id
        }
    }

    /// The one way out of Command: the session itself, its transcript, its recap or the Claude app.
    static func leave(_ session: BoardCard, of card: TaskCard, from window: NSWindow?) {
        BoardModel.shared.selection = card.id
        TaskSessions.shared.visited(card.id)
        BoardActions.open(session, from: window)
    }

    /// From Catch me up, the switcher and the side bar, when Command is in front. False: it isn't, or no card has that session,
    /// and the caller does what it does everywhere else.
    static func peek(session: String, from window: NSWindow?) -> Bool {
        let model = BoardModel.shared
        guard StudioFeatures.shared.tasksOn, window?.windowController is CommandTabController,
              let card = model.tasks.first(where: { $0.sessions.contains { $0.id == session } }) else { return false }
        CatchMeUp.shared.close()
        model.selection = card.id
        model.show(peek: Peek.Target(card: card.id, session: session))
        return true
    }

    /// From the switcher, in any tab: its session, or the board in front when there is none to go to.
    static func go(_ card: TaskCard, from window: NSWindow?) {
        if let top = card.top {
            if !peek(session: top.id, from: window) { leave(top, of: card, from: window) }
            return
        }
        BoardModel.shared.doneOpen = BoardModel.shared.doneOpen || card.lane == .done
        show(card.id, start: card.lane != .done, from: window)
    }

    /// The board in front with a card selected, its Start box open or not.
    static func show(_ id: String, start: Bool, from window: NSWindow?) {
        let model = BoardModel.shared
        CommandTabController.open(from: window)
        CatchMeUp.shared.close()
        model.filter = nil
        model.page = .board
        model.show(peek: nil)
        model.selection = id
        model.starting = start ? id : nil
    }

    static func details(_ todo: Captures.Todo, from window: NSWindow?) {
        BoardModel.shared.starting = nil
        CapturesNavigation.shared.select(todo.id)
        CapturesTabController.open(.todos, from: window)
    }

    // MARK: Done

    /// An ended session that never was a task is history: nothing to tick.
    static func canTick(_ card: TaskCard) -> Bool { card.todo != nil || card.lane != .done }

    /// Ticked by the user. A task can also be in Done because its PR merged: that one is still to tick.
    static func isTicked(_ card: TaskCard) -> Bool { card.lane == .done && card.todo?.done == true }

    static func tick(_ card: TaskCard) {
        let store = CaptureStore.shared
        guard let todo = card.todo else {
            // A session without a task: done keeps it as a done task, so it can be cleared like the rest.
            guard let session = card.top, let id = try? store.addTodo(card.title, source: nil, status: .done) else { return }
            TaskStore.shared.attach(session.id, to: id)
            TaskStore.shared.markDone(id)
            BoardModel.shared.toast = BoardToast(text: "Done: \(card.title)") {
                if let todo = store.todo(id) { store.remove(todo) }
            }
            return
        }
        if isTicked(card) {
            store.setStatus(todo.id, card.sessions.isEmpty ? .todo : .doing)
            BoardModel.shared.toast = BoardToast(text: "Reopened: \(todo.text)") { store.setStatus(todo.id, .done) }
        } else if todo.done {
            // New work had brought it back.
            TaskStore.shared.markDone(todo.id)
        } else {
            store.setStatus(todo.id, .done)
            BoardModel.shared.toast = BoardToast(text: "Done: \(todo.text)") { store.setStatus(todo.id, todo.status) }
        }
    }

    // MARK: Capture and projects

    @discardableResult
    static func capture(_ text: String, project: String?, source: String?) throws -> UUID? {
        let (title, notes) = TaskBoard.split(text)
        guard let id = try CaptureStore.shared.addTodo(title, source: source, notes: notes) else { return nil }
        if let project { TaskStore.shared.setProject(project, for: id) }
        return id
    }

    /// The main checkouts a task can be in: every repository Glance knows, and those tasks already have. A to Z.
    static func projects() -> [String] {
        let known = WorktreesModel.shared.repos.map(\.main) + TaskStore.shared.info.values.compactMap(\.project)
        return Set(known).sorted {
            TaskBoard.name(ofProject: $0).localizedCaseInsensitiveCompare(TaskBoard.name(ofProject: $1)) == .orderedAscending
        }
    }

    /// The project the board is filtered to, for a task added there.
    static func filteredProject() -> String? {
        BoardModel.shared.filter.flatMap { name in projects().first { TaskBoard.name(ofProject: $0) == name } }
    }

    /// Hands Quick Note its Task side.
    static func connectQuickNote() {
        QuickNotePanel.shared.tasks = QuickNoteTasks(
            isOn: { StudioFeatures.shared.tasksOn },
            projects: {
                // The list is empty until something has read it: the next look at the menu has it.
                if WorktreesModel.shared.repos.isEmpty { WorktreesModel.shared.refresh() }
                return projects()
            },
            add: { text, project, source in try capture(text, project: project, source: source) })
    }
}
