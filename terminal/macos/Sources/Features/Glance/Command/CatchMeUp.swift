import AppKit
import Combine
import GlanceCore
import GlanceKit

/// Catch me up (spec 2026-12-23-tasks-board-design.md §5): what needs the user, from the board's own rules, and one Claude
/// run, only when pressed, that proposes tasks for the sessions no task has. Nothing moves until `sort`.
@MainActor
final class CatchMeUp: ObservableObject {
    static let shared = CatchMeUp()
    static let tooltip = "Claude reads each session's title, project, branch and last status, reply or question, and your open tasks' names. No code."

    struct Proposal: Equatable {
        var groups: [SessionSort.Group]
        var at: Date
        var read: Int
        var leftOut: Int
    }

    enum State: Equatable { case idle, running, ready(Proposal), failed(String) }

    /// The page stands in for the board.
    @Published var isOpen = false
    @Published private(set) var state = State.idle
    /// Sessions unticked.
    @Published var off: Set<String> = []
    @Published var showsAll = false
    @Published var openGroup: String?
    /// A Sort that stopped halfway, and what takes back its first half.
    @Published private(set) var problem: BoardToast?

    private var run: ClaudeOneShot.Run?
    private var ready: AnyCancellable?

    private init() {}

    // MARK: Opening

    func open(from window: NSWindow?) {
        if !(window?.windowController is CommandTabController) { CommandTabController.open(from: window) }
        BoardModel.shared.filter = nil
        (BoardModel.shared.reply, BoardModel.shared.starting) = (nil, nil)
        isOpen = true
        NSApp.activate(ignoringOtherApps: true) // from the pet: another app may be in front
        begin()
    }

    /// The first look asks Claude; after that the last proposal stays until Again.
    func begin() { if state == .idle { ask() } }

    func close() {
        (isOpen, showsAll) = (false, false)
        problem = nil
    }

    /// In Command its peek; elsewhere the panel at that session, or the session itself where there is no panel or it isn't in there.
    func show(_ item: NeedsYouItem, from window: NSWindow?) {
        if TaskActions.peek(session: item.id, from: window) { return }
        if NeedsYouPanel.isOn, BoardModel.shared.calls.contains(where: { $0.id == item.id }) { NeedsYouPanel.shared.open(at: item.id) } else { BoardActions.open(item.session, from: window) }
    }

    // MARK: The run

    func ask() {
        run?.cancel()
        (off, openGroup, showsAll, problem, state) = ([], nil, false, nil, .running)
        // Before the board has read everything it would look as if there were nothing to sort.
        ready = BoardModel.shared.$tasksReady.first { $0 }.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.send() }
        }
    }

    private func send() {
        let asked = SessionSort.asked(BoardModel.shared.tasks)
        func done(_ groups: [SessionSort.Group]) {
            state = .ready(Proposal(groups: groups, at: Date(), read: asked.sessions.count, leftOut: asked.leftOut))
        }
        guard !asked.sessions.isEmpty else { return done([]) }
        run = ClaudeRunner.run(prompt: SessionSort.prompt(asked), tools: [], model: nil) { [weak self] event in
            guard let self else { return }
            switch event {
            case .done(let text):
                run = nil
                if let groups = SessionSort.groups(from: text, asked: asked) { done(groups) } else { state = .failed("Claude's answer couldn't be read.") }
            case .failed(let why):
                run = nil
                state = .failed(why)
            case .text, .tool: break
            }
        }
    }

    // MARK: The proposal

    /// As it holds on the board now.
    var groups: [SessionSort.Group] {
        guard case .ready(let proposal) = state else { return [] }
        return SessionSort.current(proposal.groups, on: BoardModel.shared.tasks)
    }

    var chosen: [SessionSort.Group] {
        groups.compactMap { group in
            var group = group
            group.picks.removeAll { off.contains($0.id) }
            return group.picks.isEmpty ? nil : group
        }
    }

    func toggle(_ ids: [String]) {
        if ids.allSatisfy({ !off.contains($0) }) { off.formUnion(ids) } else { off.subtract(ids) }
    }

    func sort() {
        guard apply(chosen, says: { "Sorted \($0) \($0 == 1 ? "session" : "sessions")" }) else { return }
        state = .idle
        close()
    }

    /// Ready's Finished row: each to Done, as a task of its own.
    func clear(_ finished: [TaskCard]) {
        let picks = finished.compactMap { card in card.top.map { SessionSort.Pick(id: $0.id, name: card.title, was: card.title) } }
        _ = apply([.init(goal: .finished, picks: picks)]) { "Done: \($0) finished \($0 == 1 ? "session" : "sessions")" }
    }

    private func apply(_ groups: [SessionSort.Group], says: (Int) -> String) -> Bool {
        let model = BoardModel.shared
        guard TaskStore.shared.isReadable, !groups.isEmpty else { return false }
        var sorter = SessionSorter(todos: CaptureStore.shared, tasks: TaskStore.shared)
        // Only a checkout Glance knows: a session's own folder can be a worktree or the Claude app's.
        let known = Set(TaskActions.projects())
        do {
            try sorter.apply(groups) { sessions in
                let mains = sessions.compactMap { model.entries[$0]?.main }.filter(known.contains)
                return Dictionary(grouping: mains, by: { $0 }).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
            }
        } catch {
            let done = sorter
            var undo: (() -> Void)?
            if done.count > 0 { undo = { done.undo() } }
            let toast = BoardToast(text: "Couldn't save after \(done.count): \(error.localizedDescription)", undo: undo)
            if isOpen { problem = toast } else { model.toast = toast }
            return false
        }
        let done = sorter
        model.toast = BoardToast(text: says(sorter.count), seconds: 15) { done.undo() }
        return true
    }

    func undoHalf() {
        problem?.undo?()
        problem = nil
    }
}
