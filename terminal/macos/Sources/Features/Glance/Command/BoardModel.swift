import AppKit
import Combine
import GlanceCore
import GlanceKit

/// A line at the foot of the tasks board for a few seconds, with what takes the action back.
struct BoardToast: Identifiable {
    let id = UUID()
    let text: String
    var seconds = 5.0
    var undo: (@MainActor () -> Void)?
}

/// All the peek draws, so it redraws only when something on it changed.
struct PeekFacts: Equatable {
    var card: TaskCard
    var session: BoardCard
    /// The session's own, which needn't be its card's.
    var need: TaskNeed
    /// What an answer or a reply is for (`NeedsYouItem.mark`, `draftKey`).
    var item: NeedsYouItem
    var steps: [Peek.Step]
    var lines: [Peek.Line]
    var said: String?
    var pictures: [ProofCapture]
    var turns: [Peek.Turn]
}

/// The board's data (spec §5 "Data"): the ledger's sessions via `WorktreesModel`, Studio's links, Needs You's prompts, Work
/// records and each live transcript's tail. No Claude process and no polling of Claude. It runs in full only while the board or
/// its side bar is on screen; for the pet's count and the Needs you panel it runs light (spec 2026-12-23, "Always on, but
/// light"): no pull requests, and the ledger alone instead of every worktree's git. Files are read off the main thread.
@MainActor
final class BoardModel: ObservableObject {
    static let shared = BoardModel()

    @Published private(set) var cards: [BoardCard] = []
    @Published private(set) var entries: [String: BoardEntry] = [:]
    @Published private(set) var loaded = false
    @Published var filter: String? {
        didSet {
            guard filter != oldValue else { return }
            asking = []
            if let peek, !visibleTasks.contains(where: { $0.id == peek.card }) { show(peek: nil) }
            if let branch, !shownBranches.contains(where: { $0.path == branch }) { self.branch = nil }
            if shows != nil, shownBranches.isEmpty { shows = nil }
        }
    }
    @Published var selection: String?
    @Published var reply: String?
    @Published var notice: String?
    /// With `Feature.tasks`: the to-dos with their sessions, and the sessions no task has. `selection` is then a card's
    /// key (`reply` stays a session's id), and it keeps the last board until the live transcripts are read.
    @Published private(set) var tasks: [TaskCard] = []
    @Published private(set) var tasksReady = false
    /// The sessions waiting for the user, for the Needs you panel. Empty when the model doesn't run; until the transcripts
    /// are read (`settled`) only the ones with a prompt.
    @Published private(set) var queue: [NeedsYouItem] = []
    /// The ones of `queue` the pet and the panel speak up for (`BoardSource.calls`). Catch me up has them all.
    @Published private(set) var calls: [NeedsYouItem] = []
    /// The working sessions among those.
    private(set) var callsWorking = 0
    /// Whose sessions the tasks board shows, kept for the next launch.
    @Published var source = BoardSource(rawValue: BoardModel.defaults.string(forKey: BoardModel.sourceKey) ?? "") ?? .glance {
        didSet {
            guard source != oldValue else { return }
            Self.defaults.set(source.rawValue, forKey: Self.sourceKey)
            // On a card that may be gone from the board, they would still take its keys.
            (selection, reply, starting, asking) = (nil, nil, nil, [])
            show(peek: nil)
            rebuild()
        }
    }
    /// The card whose Start box is open. The Start box hangs from a card, and beside a peek the Inbox has none.
    @Published var starting: String? {
        didSet {
            guard starting != nil else { return }
            page = .board
            show(peek: nil)
        }
    }
    /// Tasks whose worktree is being made for a session: Start waits, so it can't run twice.
    @Published var creating: Set<UUID> = []
    @Published var doneOpen = false
    @Published var finishedOpen = false
    @Published var toast: BoardToast?
    /// The session beside the tasks board. It outlives leaving Command, not a restart.
    @Published private(set) var peek: Peek.Target?
    @Published private(set) var peeked: PeekFacts?
    /// The peek's field was asked for (r) and hasn't the keyboard yet: letters typed meanwhile aren't commands.
    @Published var peekField = false
    /// Inbox's field, half typed: a peek folds that lane away.
    var newTask = ""
    enum Page { case board, map }
    /// Board or Map. It outlives leaving Command, not a restart.
    @Published var page = Page.board { didSet { if page != oldValue { (asking, shows) = ([], nil) } } }
    /// The Map's rows, of every project.
    @Published private(set) var branches: [BranchRow] = []
    @Published var branchSelection: String?
    /// The worktree beside the Map when no session of it is on the board to peek.
    @Published private(set) var branch: String?
    enum MapFilter { case agents, servers, safe }
    /// The Map shows only the rows of the header's number that was clicked.
    @Published var shows: MapFilter? { didSet { if shows != oldValue { asking = [] } } }
    /// What the open question would delete.
    @Published var asking: [BranchRow] = []
    /// The last full read: `trees` can be the light one, without files or branches, which would call everything unmerged.
    private var fullTrees: [RepoTree] = []
    private var turns: [String: [Peek.Turn]] = [:]
    private var taskFacts: [String: SessionFacts] = [:]
    /// The reply box's field has the keyboard (the key monitor tells it from any other field by this).
    var replyHasKeyboard = false

    private static let defaults = UserDefaults(suiteName: "dev.glance.Glance") ?? .standard
    private static let sourceKey = "glance.board.source"
    private static let feedTail: UInt64 = 1 << 20
    private static let prSlots = 2
    /// A hung `gh` is stopped after this long and counts as a failed lookup, retried at the normal rate.
    private static let prTimeout: TimeInterval = 30
    /// A structural change (a link, a prompt, a record) shows at once (`queueRebuild`'s default, 0.15 s: a literal, as a
    /// default argument can't read a main-actor constant); a transcript tick moves only a card's "since" and its
    /// place in its lane, so ticks from many sessions are folded into one redraw a second.
    private static let tickDelay: TimeInterval = 1
    /// How often a tab outside git is asked whether its `claude` is still running (a kernel process check, not Claude).
    private static let linkCheckInterval: TimeInterval = 10
    /// Light, what no file reports (a killed `claude`, a Claude app session gone quiet) may show this late.
    private static let lightCheckInterval: TimeInterval = 30

    private enum Level { case off, light, full }

    private var watchers = 0
    private var queueWatchers = 0
    private var level = Level.off
    private let ledger = LedgerTrees()
    /// The ledger's sessions by worktree, from `WorktreesModel` in full and from `ledger` when light.
    private var trees: [RepoTree] = []
    private var flagOn = StudioFeatures.shared.isOn(.commandCenter)
    private var tasksOn = StudioFeatures.shared.tasksOn
    private var flagWatch: AnyCancellable?
    private var active: Bool { level != .off }
    private var subscriptions: [AnyCancellable] = []
    private var observers: [NSObjectProtocol] = []
    private var linkTimer: Timer?
    private var feeds: [String: TimelineFeed] = [:]
    private var live: [String: SessionLive] = [:]
    private var said: [String: SessionFacts] = [:]
    private let claudeApp = ClaudeAppSessions()
    /// The Claude app's sessions, by Claude's session id.
    private var app: [String: ClaudeAppSession] = [:]
    private var feedStarted: [String: Date] = [:]
    private var activated = Date.distantPast
    /// Every live transcript has been read since the board came on screen: before that a working session looks idle, which
    /// on the tasks board means it's the user's turn.
    @Published private(set) var settled = false
    private static let settleLimit: TimeInterval = 2
    private var read: [String: ReadFacts] = [:]
    private var linkFacts: [String: LinkOnlyFacts] = [:]
    private var prs: [String: BoardPR] = [:]
    private var prLooked: [String: Date] = [:]
    private var prRunning = 0
    /// The sessions of the latest rebuild, for the next PR lookup when one finishes.
    private var prCandidates: [BoardEntry] = []
    private var reading = false
    private var readAgain = false
    private var checkingLinks = false
    private var pendingRebuild: DispatchWorkItem?
    private var pendingDue = Date.distantFuture

    /// What's read off the main thread for one session.
    struct ReadFacts: Sendable {
        var title: String
        var record: WorkRecord?
        var setup: ProofSetup?
        var transcript: String?
        /// `WorkStore.stamp` taken before the record was read: the record is read again only when it moves.
        var stamp: Date
    }

    private init() {
        // `$enabled` sends the new set before it is stored, so the value it sends is the one to go by.
        flagWatch = StudioFeatures.shared.$enabled.dropFirst().sink { [weak self] enabled in
            guard let self else { return }
            self.flagOn = enabled.contains(.commandCenter)
            let tasksOn = StudioFeatures.tasksOn(in: enabled)
            // A selection and a filter mean different things to the two boards.
            if tasksOn != self.tasksOn {
                (self.selection, self.filter, self.reply, self.starting) = (nil, nil, nil, nil)
                (self.page, self.branches, self.branchSelection) = (.board, [], nil)
                self.show(peek: nil)
                (self.tasks, self.tasksReady) = ([], false)
                self.tasksOn = tasksOn
                // Under a board on show it starts again: the transcripts are read for more once there are tasks.
                if self.active { self.run(.off) }
            }
            self.settle()
        }
    }

    func start() {
        watchers += 1
        settle()
    }

    func stop() {
        watchers = max(0, watchers - 1)
        settle()
    }

    /// Only `queue` (and `cards`) kept up to date: the pet and the Needs you panel.
    func startQueue() {
        queueWatchers += 1
        settle()
    }

    func stopQueue() {
        queueWatchers = max(0, queueWatchers - 1)
        settle()
    }

    /// Full while someone shows the board, light while only the queue is wanted; follows the features too, including one
    /// going on or off under a board that is already showing.
    private func settle() {
        run(!flagOn ? .off : watchers > 0 ? .full : queueWatchers > 0 && tasksOn ? .light : .off)
    }

    /// Between light and full everything read so far stays, so opening the board never empties the queue.
    private func run(_ next: Level) {
        guard next != level else { return }
        let was = level
        level = next
        if was == .full {
            WorktreesModel.shared.stop()
            WorktreeSizes.shared.want([])
            CommandWatch.shared.stop()
        }
        if was == .light { ledger.stop() }
        linkTimer?.invalidate()
        linkTimer = nil
        subscriptions = []
        guard active else { return deactivate() }
        if was == .off { activate() }
        if next == .full {
            if trees.isEmpty { trees = WorktreesModel.shared.repos }
            fullTrees = WorktreesModel.shared.repos
            subscriptions = [WorktreesModel.shared.refreshed.sink { [weak self] in self?.took($0) },
                             CommandWatch.shared.changed.sink { [weak self] in
                                 // A peeked session's server can run outside every worktree: no row changes then.
                                 self?.objectWillChange.send()
                                 self?.queueRebuild(readFiles: false, after: 0)
                             }]
            WorktreesModel.shared.start()
            if tasksOn { CommandWatch.shared.start { [weak self] in self?.watched ?? [] } }
        } else {
            subscriptions = [ledger.$trees.dropFirst().sink { [weak self] in self?.took($0) }]
            ledger.start()
        }
        let timer = Timer(timeInterval: next == .full ? Self.linkCheckInterval : Self.lightCheckInterval, repeats: true) { _ in
            MainActor.assumeIsolated { BoardModel.shared.slowCheck() }
        }
        timer.tolerance = next == .full ? 0 : 5
        RunLoop.main.add(timer, forMode: .common)
        linkTimer = timer
        queueRebuild(readFiles: true)
    }

    private func took(_ trees: [RepoTree]) {
        guard trees != self.trees || level == .full && trees != fullTrees else { return }
        self.trees = trees
        if level == .full { fullTrees = trees }
        queueRebuild(readFiles: true)
    }

    private func activate() {
        activated = Date()
        settled = false
        followTasks()
        let center = NotificationCenter.default
        for name in [Notification.Name.glanceSessionLinksChanged, .glancePromptsChanged, .workRecordChanged] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.queueRebuild(readFiles: name != .glancePromptsChanged) }
            })
        }
    }

    private func deactivate() {
        taskSubscriptions = []
        claudeApp.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        pendingRebuild?.cancel()
        pendingRebuild = nil
        pendingDue = .distantFuture
        feeds.values.forEach { $0.stop() }
        feeds = [:]
        live = [:]
        said = [:]
        turns = [:]
        feedStarted = [:]
        queue = []
        calls = []
        callsWorking = 0
    }

    private var taskSubscriptions: [AnyCancellable] = []

    private func followTasks() {
        guard tasksOn else {
            taskSubscriptions = []
            claudeApp.stop()
            return
        }
        claudeApp.start()
        taskSubscriptions = [
            CaptureStore.shared.$todos.dropFirst().sink { [weak self] _ in self?.queueRebuild(readFiles: false, after: 0) },
            TaskStore.shared.$info.dropFirst().sink { [weak self] _ in self?.queueRebuild(readFiles: false, after: 0) },
            claudeApp.$sessions.dropFirst().sink { [weak self] sessions in
                // A `/clear` there gives a new id too: the task follows it.
                for session in sessions { session.earlier.forEach { TaskStore.shared.carry(from: $0, to: session.session) } }
                self?.queueRebuild(readFiles: true, after: 0)
            },
            claudeApp.$loaded.dropFirst().sink { [weak self] _ in self?.queueRebuild(readFiles: false, after: 0) },
        ]
    }

    // MARK: Derived

    /// The tasks of the chosen source, of every project.
    var sourceTasks: [TaskCard] { tasks.filter(source.shows) }

    var visibleTasks: [TaskCard] { TaskBoard.filtered(sourceTasks, by: filter) }

    /// A source's open sessions in the project on show: what the header says once it is picked.
    func openSessions(of source: BoardSource) -> Int {
        TaskBoard.openSessions(TaskBoard.filtered(tasks, by: filter).filter { source.shows($0) && $0.lane != .done && !$0.isFinished })
    }

    var lanes: [TaskLane: Int] { TaskBoard.lanes(visibleTasks, facts: taskFacts) }

    var visible: [BoardCard] { filter.map { name in cards.filter { $0.project == name } } ?? cards }

    var projects: [(name: String, count: Int)] {
        Dictionary(grouping: cards, by: \.project).map { ($0.key, $0.value.count) }.sorted { $0.name < $1.name }
    }

    func prompt(for card: BoardCard) -> PendingPrompt? {
        guard case .studio(let surface) = card.place else { return nil }
        return prompt(surface: surface, session: card.id)
    }

    /// By split and session: after /clear or a resume in that tab, until the board moves the card, the split's prompt
    /// belongs to another session and isn't this card's to show.
    private func prompt(surface: UUID, session: String) -> PendingPrompt? {
        BoardPromptGuard.prompt(in: NeedsYouStudio.shared.prompts, surface: surface, session: session,
                                linked: GlanceTerminalHost.shared.sessionLink(for: surface)?.sessionID)
    }

    // MARK: The Map

    private var filteredBranches: [BranchRow] { branches.filter { filter == nil || $0.project == filter } }
    var safeBranches: [BranchRow] { filteredBranches.filter(\.safe) }
    var servers: [LocalServer] { filteredBranches.flatMap(\.servers) }
    var agents: [RunningAgent] { filteredBranches.flatMap(\.agents) }
    var shownBranches: [BranchRow] {
        switch shows {
        case nil: filteredBranches
        case .safe: safeBranches
        case .servers: filteredBranches.filter { !$0.servers.isEmpty }
        case .agents: filteredBranches.filter { !$0.agents.isEmpty }
        }
    }

    /// What the peeked session left running, wherever that is, and all that runs in its worktree.
    var peekedServers: [LocalServer] {
        guard let session = peeked?.session else { return [] }
        let near = peekedRow?.servers ?? []
        return CommandWatch.shared.servers.filter { session.started($0) || near.contains($0) }
    }

    /// The row of the worktree beside the Map.
    var branchRow: BranchRow? { branch.flatMap { path in branches.first { $0.path == path } } }

    /// The peeked session's worktree; `peekedBranch` when it isn't the main checkout, which has nothing to delete.
    private var peekedRow: BranchRow? {
        guard let path = peeked?.session.worktree.map(BoardWorktrees.key) else { return nil }
        return branches.first { BoardWorktrees.key($0.path) == path }
    }
    var peekedBranch: BranchRow? { peekedRow.flatMap { $0.isMain ? nil : $0 } }

    /// The question is about the one worktree beside the page, and shows there.
    var asksInPeek: Bool { asking.count == 1 && asking[0].path == (branchRow ?? peekedBranch)?.path }

    func card(of row: BranchRow) -> TaskCard? { row.session.flatMap { id in tasks.first { $0.sessions.contains { $0.id == id } } } }

    /// A row's click and ↵: its session if the board has it, else the worktree itself. The same row again closes it.
    func show(branch row: BranchRow) {
        branchSelection = row.path
        if let id = row.session, let card = card(of: row) {
            selection = card.id
            show(peek: peek?.session == id ? nil : Peek.Target(card: card.id, session: id))
        } else {
            let next = branch == row.path ? nil : row.path
            show(peek: nil)
            branch = next
        }
    }

    // MARK: The peek

    func show(peek target: Peek.Target?) {
        if asksInPeek { asking = [] }
        if branch != nil { branch = nil }
        guard target != peek else { return }
        peek = target
        if target == nil { peekField = false } else { starting = nil }
        buildPeek()
    }

    private func buildPeek() {
        let card = peek.flatMap { peek in tasks.first { $0.id == peek.card } }
        guard let card, let session = card.sessions.first(where: { $0.id == peek?.session }) else {
            if peeked != nil { peeked = nil }
            return
        }
        let facts = taskFacts[session.id], record = read[session.id]?.record, notes = record?.notes ?? []
        let need = TaskBoard.need(session, facts: facts), prompt = prompt(for: session)
        let next = PeekFacts(card: card, session: session, need: need,
                             item: NeedsYouItem(session: session, title: card.title, isOneOfSeveral: card.sessions.count > 1,
                                                reason: prompt == nil ? .replied : .prompt, why: need.why,
                                                said: facts?.message ?? facts?.claudeSaid, prompt: prompt),
                             steps: Peek.steps(session, files: changedFiles(session), lane: need.lane),
                             lines: Peek.lines(session, notes: notes), said: Peek.said(session, notes: notes, facts: facts),
                             pictures: Array((record?.captures ?? []).filter { $0.kind != .file }.sorted { $0.at < $1.at }.suffix(2)),
                             turns: turns[session.id] ?? [])
        if peeked != next { peeked = next }
    }

    private func changedFiles(_ card: BoardCard) -> Int {
        guard let path = card.worktree.map(BoardWorktrees.key) else { return 0 }
        return trees.lazy.flatMap(\.worktrees).first { BoardWorktrees.key($0.path) == path }?.files.filter { $0.author == .session(card.id) }.count ?? 0
    }

    // MARK: Rebuilding

    /// Coalesces the bursts a turn produces (a link, a prompt, a record) into one rebuild. Whatever is already waiting
    /// and due sooner covers a later request.
    private func queueRebuild(readFiles: Bool, after delay: TimeInterval = 0.15) {
        guard active else { return }
        if readFiles { readAgain = true }
        let due = Date().addingTimeInterval(delay)
        if pendingRebuild != nil, pendingDue <= due { return }
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pendingRebuild = nil
                self.pendingDue = .distantFuture
                self.rebuild()
                if self.readAgain {
                    self.readFiles()
                    self.checkLinkOnly()
                }
            }
        }
        pendingRebuild = work
        pendingDue = due
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func rebuild() {
        guard active else { return }
        let waiting = Set(NeedsYouStudio.shared.prompts.compactMap { UUID(uuidString: $0.surface) })
        app = tasksOn ? Dictionary(claudeApp.sessions.map { ($0.session, $0) }, uniquingKeysWith: { $0.lastActivity > $1.lastActivity ? $0 : $1 }) : [:]
        let attached = tasksOn ? Set(TaskStore.shared.info.values.flatMap { $0.sessions.map(\.id) }) : []
        var merged = BoardEntries.merge(trees: trees, links: GlanceTerminalHost.shared.allSessionLinks(),
                                        waiting: waiting, linkOnly: linkFacts,
                                        keeping: attached.union(app.values.filter { $0.isShown(Date()) }.map(\.session)))
        merged = BoardEntries.adding(Array(app.values), to: merged, attached: attached, now: Date())
        let byID = Dictionary(uniqueKeysWithValues: merged.map { ($0.id, $0) })
        if entries != byID { entries = byID }
        syncFeeds(merged)
        let next = merged.map(card)
        if cards != next { cards = next }
        if tasksOn {
            rebuildTasks(next)
            prCandidates = merged
            lookUpPRs()
            return
        }
        // A filter whose project has no sessions any more would leave the board empty with no way to see why. Only once
        // the first read is in: before it the cards are the ledger's and may lack the project.
        if loaded, filter != nil { filter = SessionBoard.keeping(filter: filter, in: next) }
        if let selection, !next.contains(where: { $0.id == selection }) { self.selection = nil }
        prCandidates = merged
        lookUpPRs()
    }

    /// The tasks from the to-dos, what is kept beside them and the sessions as they are now.
    private func rebuildTasks(_ sessions: [BoardCard]) {
        if !settled {
            settled = loaded && (claudeApp.loaded && feeds.keys.allSatisfy { said[$0] != nil } || Date().timeIntervalSince(activated) > Self.settleLimit)
            if !settled { queueRebuild(readFiles: false, after: 0.2) }
        }
        let prompts = NeedsYouStudio.shared.prompts
        var facts: [String: SessionFacts] = [:]
        for card in sessions {
            // Unread: followed only just now. A transcript still silent after that has nothing in it yet.
            let fresh = feedStarted[card.id].map { Date().timeIntervalSince($0) < Self.settleLimit } ?? false
            if said[card.id] == nil, fresh { queueRebuild(readFiles: false, after: Self.settleLimit) }
            guard var fact = said[card.id] ?? (fresh && !card.isWaiting ? nil : SessionFacts()) else { continue }
            if card.isWaiting, case .studio(let surface) = card.place {
                switch prompts.first(where: { UUID(uuidString: $0.surface) == surface })?.kind {
                case .question: fact.asking = .question
                case .plan: fact.asking = .plan
                default: fact.asking = .permission
                }
                fact.ask = prompt(for: card).flatMap { BoardPromptGuard.line($0, session: card.id) }
            }
            if case .claudeApp = card.place, let session = app[card.id] { fact.add(session) }
            let record = read[card.id]?.record
            fact.next = record?.pending.first { !$0.done }?.text
            fact.failedAt = record.flatMap { ProofReview.latestRuns($0).filter { !$0.ok }.map(\.at).max() }
            facts[card.id] = fact
        }
        taskFacts = facts
        let next = TaskBoard.cards(todos: CaptureStore.shared.todos, info: TaskStore.shared.info, sessions: sessions, facts: facts)
        let shown = Dictionary(uniqueKeysWithValues: sessions.compactMap { card in prompt(for: card).map { (card.id, $0) } })
        let waiting = TaskBoard.waiting(next, facts: facts, prompts: shown,
                                        unclaimed: prompts.filter { one in !shown.values.contains { $0.surface == one.surface } })
        let queue = settled ? waiting : waiting.filter { $0.reason == .prompt }
        if self.queue != queue { self.queue = queue }
        let quiet = Set(next.filter { !source.calls($0) }.flatMap(\.sessions).map(\.id))
        callsWorking = sessions.filter { $0.isWorking && !quiet.contains($0.id) }.count
        let calls = queue.filter { !quiet.contains($0.session.id) }
        if self.calls != calls { self.calls = calls }
        guard settled else { return }
        if tasks != next { tasks = next }
        if !tasksReady { tasksReady = true }
        if let filter { self.filter = TaskBoard.keeping(filter: filter, in: next.filter(source.shows)) }
        let moved = peek.flatMap { Peek.follow($0, in: next) }
        // Its card's key changed (it joined a task, or was ticked): the selection goes along.
        if let moved, selection == peek?.card, moved.card != selection { selection = moved.card }
        if let selection, !next.contains(where: { $0.id == selection }) { self.selection = nil }
        // Its to-do was deleted or finished somewhere else.
        if let starting, next.first(where: { $0.id == starting }).map({ $0.todo == nil || $0.lane == .done }) ?? true { self.starting = nil }
        // Not `moved` as it is: a filter or a Start box may have closed the peek above.
        if peek != nil, moved != peek {
            peek = moved
            if moved == nil { peekField = false }
        }
        buildPeek()
        if level == .full { buildMap(facts) }
    }

    /// The open sessions whose `claude` and transcript are known.
    private var watched: [CommandWatch.Session] {
        let pids = Dictionary(fullTrees.flatMap { $0.worktrees.flatMap { tree in tree.sessions.filter { tree.live.contains($0.id) } } }.compactMap { one in one.pid.map { (one.id, $0) } },
                              uniquingKeysWith: { a, _ in a })
        return cards.compactMap { card in
            guard !card.isEnded, let pid = pids[card.id], let transcript = card.transcript else { return nil }
            return CommandWatch.Session(id: card.id, transcript: transcript, pid: pid)
        }
    }

    private func buildMap(_ facts: [String: SessionFacts]) {
        let rows = BranchMap.rows(trees: fullTrees, cards: tasks, facts: facts, app: Bundle.main.bundlePath,
                                  servers: CommandWatch.shared.servers, listening: CommandWatch.shared.listening, agents: CommandWatch.shared.agents)
        if branches != rows { branches = rows }
        if let branch, !rows.contains(where: { $0.path == branch }) { self.branch = nil }
        if let branchSelection, !rows.contains(where: { $0.path == branchSelection }) { self.branchSelection = nil }
        // What stopped being safe leaves the question, and one no page shows any more takes no Esc.
        let asked = page == .map || asksInPeek ? rows.filter { row in row.safe && asking.contains { $0.path == row.path } } : []
        if asking != asked { asking = asked }
        if shows != nil, shownBranches.isEmpty { shows = nil }
        WorktreeSizes.shared.want(rows.filter(\.safe))
    }

    private func card(_ entry: BoardEntry) -> BoardCard {
        let facts = read[entry.id]
        let pr = entry.branch.flatMap { prs[Self.prKey(repo: entry.repo ?? entry.main, branch: $0)] }
        let proofFacts = ProofFacts(uncommitted: false, prChecksFailing: pr?.checks == .failing, prMerged: pr?.merged ?? false)
        let record = facts?.record ?? WorkRecord(session: entry.id, updated: entry.started)
        var waiting: String?
        if case .studio(let surface) = entry.place, let prompt = prompt(surface: surface, session: entry.id) {
            waiting = Self.promptTitle(prompt)
        }
        var session = live[entry.id]
        var title = facts?.title
        if case .claudeApp(_, let running) = entry.place {
            title = (entry.task ?? title).map(SessionName.clean).flatMap { $0.isEmpty ? nil : $0 }
            // A turn cut off by the app quitting is never finished in the transcript: silence ends it here.
            if !running, Date().timeIntervalSince(session?.lastActivity ?? .distantPast) > ClaudeAppSession.quietAfter { session = nil }
        }
        // The summary's title is a file read, so until the background read has it the name is the task's.
        return BoardCard(id: entry.id, title: title ?? SessionName.fallback(entry.id, task: entry.task),
                         project: entry.project, repo: entry.repo, branch: entry.branch, worktree: entry.worktree,
                         cwd: facts?.record?.cwd ?? entry.cwd, transcript: entry.transcript ?? facts?.transcript,
                         place: entry.place, state: SessionBoard.state(live: session, waitingTitle: waiting, ended: entry.ended),
                         pill: ProofReview.pill(record, setup: facts?.setup, facts: proofFacts),
                         gaps: ProofReview.gaps(record, setup: facts?.setup, facts: proofFacts),
                         dots: SessionBoard.dots(record: facts?.record, setup: facts?.setup),
                         pending: record.pending.filter { !$0.done }.count,
                         capture: record.captures.filter { $0.kind != .file }.max { $0.at < $1.at }, pr: pr,
                         failing: SessionBoard.failing(facts?.record), mixed: entry.mixed,
                         activity: session?.lastActivity ?? app[entry.id]?.lastActivity ?? entry.ended ?? record.updated)
    }

    /// The same words as the Glance view's prompt card.
    static func promptTitle(_ prompt: PendingPrompt) -> String {
        if let question = prompt.screen.question, !question.isEmpty { return question }
        switch prompt.kind {
        case .permission: return "Claude wants to use \(prompt.call.name)"
        case .question: return "Claude has a question"
        case .plan: return "Claude's plan is ready"
        }
    }

    // MARK: Transcript tails

    /// One feed per live session with a transcript; ended sessions have none.
    private func syncFeeds(_ merged: [BoardEntry]) {
        let wanted = Dictionary(uniqueKeysWithValues: merged.filter(\.live).compactMap { entry -> (String, String)? in
            if case .claudeApp(_, let running) = entry.place, app[entry.id]?.needsTranscript(running: running, now: Date()) == false { return nil }
            guard let path = entry.transcript ?? read[entry.id]?.transcript else { return nil }
            return (entry.id, path)
        })
        for (id, feed) in feeds where wanted[id] == nil {
            feed.stop()
            feeds[id] = nil
            live[id] = nil
            said[id] = nil
            turns[id] = nil
            feedStarted[id] = nil
        }
        for (id, path) in wanted where feeds[id]?.path != path {
            let feed = feeds[id] ?? TimelineFeed(initialLimit: Self.feedTail, rolls: true)
            feed.onChange = { [weak self] timeline in
                guard let self else { return }
                // A hook writes its record as the tool runs, and the tool's result lands in the transcript about then.
                self.refreshProof([id])
                let said = self.tasksOn ? SessionFacts(timeline) : nil
                let turns = self.tasksOn ? Peek.turns(timeline) : []
                guard self.live[id] != timeline.live || self.said[id] != said || self.turns[id] != turns else { return }
                self.live[id] = timeline.live
                self.said[id] = said
                self.turns[id] = turns
                self.readSuggestions([id])
                self.queueRebuild(readFiles: false, after: Self.tickDelay)
            }
            if feeds[id] == nil { feedStarted[id] = Date() }
            feed.follow(path, root: nil)
            feeds[id] = feed
        }
    }

    /// What Claude suggested in these sessions, and what became of it in the Claude app.
    private func readSuggestions(_ ids: [String]) {
        guard tasksOn else { return }
        let sources = ids.compactMap { id -> SuggestionStore.Source? in
            guard let entry = entries[id], let path = entry.transcript ?? read[id]?.transcript else { return nil }
            return SuggestionStore.Source(session: id, transcript: path, project: SuggestedTasks.project(of: entry.cwd) ?? entry.main)
        }
        Task {
            await SuggestionStore.shared.read(sources)
            for session in claudeApp.sessions where !session.suggested.isEmpty { SuggestionStore.shared.settle(session.suggested) }
        }
    }

    // MARK: Files, off the main thread

    private func readFiles() {
        guard active, !reading else { return }
        reading = true
        readAgain = false
        let wanted = Array(entries.values)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let store = WorkStore()
            let projects = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects").path
            var setups: [String: ProofSetup?] = [:]
            var next: [String: ReadFacts] = [:]
            for entry in wanted {
                let stamp = store.stamp(session: entry.id)
                let record = store.record(session: entry.id)
                let folder = record.flatMap(ProofRecords.folder(of:)) ?? entry.worktree ?? entry.cwd
                var setup: ProofSetup?
                if let folder {
                    if let known = setups[folder] { setup = known }
                    else {
                        setup = ProofSetupFile.load(cwd: folder).setup
                        setups[folder] = setup
                    }
                }
                let folders = [record?.cwd, entry.cwd, entry.worktree].compactMap { $0 }
                next[entry.id] = ReadFacts(title: SessionName.of(entry.id, task: entry.task), record: record, setup: setup,
                                           transcript: entry.transcript ?? BoardEntries.transcript(session: entry.id, folders: folders, projects: projects),
                                           stamp: stamp)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reading = false
                    guard self.active else { return }
                    self.read = next
                    self.loaded = true
                    self.rebuild()
                    self.readSuggestions(Array(self.entries.keys))
                    if self.readAgain { self.readFiles() }
                }
            }
        }
    }

    // MARK: Records that changed under us

    private var proofDirty = Set<String>()
    private var refreshingProof = false

    /// What the slow timer does: the records of the cards on show (a session waiting on a tool ticks no transcript), and
    /// the tabs outside git.
    private func slowCheck() {
        if level == .light { ledger.refresh() }
        refreshProof((tasksOn ? cards : visible).map(\.id))
        checkLinkOnly()
        // One of the Claude app's that went quiet changes nothing on disk.
        if cards.contains(where: { if case .claudeApp = $0.place { $0.isWorking } else { false } }) { queueRebuild(readFiles: false) }
    }

    /// Hooks and the CLI write records without telling the app. For these sessions, stat the record and summary off the
    /// main thread and read again only those whose time moved (`RecordFreshness`); the proof setup and transcript found
    /// by the last full read are kept. Sessions asked for meanwhile wait for the one in flight.
    private func refreshProof(_ ids: [String]) {
        guard active else { return }
        proofDirty.formUnion(ids)
        guard !refreshingProof else { return }
        let wanted = proofDirty.filter { read[$0] != nil }.sorted()
        proofDirty = []
        guard !wanted.isEmpty else { return }
        refreshingProof = true
        let seen = read.mapValues(\.stamp)
        let tasks = entries.mapValues(\.task)
        let previous = read
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let store = WorkStore()
            let moved = RecordFreshness.changed(sessions: wanted, seen: seen) { store.stamp(session: $0) }
            var fresh: [String: ReadFacts] = [:]
            for id in moved {
                guard var facts = previous[id] else { continue }
                facts.stamp = store.stamp(session: id)
                facts.record = store.record(session: id)
                facts.title = SessionName.of(id, task: tasks[id] ?? nil)
                fresh[id] = facts
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.refreshingProof = false
                    guard self.active else { return }
                    for (id, facts) in fresh where self.read[id] != nil { self.read[id] = facts }
                    if !fresh.isEmpty { self.queueRebuild(readFiles: false) }
                    if !self.proofDirty.isEmpty { self.refreshProof([]) }
                }
            }
        }
    }

    // MARK: Tabs the ledger doesn't know

    /// A tab outside git has a link and nothing else, and its link outlives an exited `claude`. Whether `claude` still
    /// runs there is a process check, and when the transcript began and last changed are file stats: both off the main
    /// thread. Only the splits' foreground processes are read here, as they need the terminal.
    private func checkLinkOnly() {
        guard active, !checkingLinks else { return }
        let links = BoardEntries.linkOnly(trees: trees, links: GlanceTerminalHost.shared.allSessionLinks())
        guard !links.isEmpty || !linkFacts.isEmpty else { return }
        checkingLinks = true
        let foreground = GlanceTerminalHost.shared.foregroundPIDs()
        let known = linkFacts
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var next: [String: LinkOnlyFacts] = [:]
            for link in links {
                let running = SessionClaudePID.find(foregroundPID: foreground[link.surface], sessionID: link.sessionID,
                                                    cwd: link.cwd) != nil
                let stats = try? URL(fileURLWithPath: link.transcriptPath)
                    .resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                // A transcript that can't be read keeps the times it had, so the facts don't change on every check.
                let started = stats?.creationDate ?? stats?.contentModificationDate ?? known[link.sessionID]?.started ?? Date()
                let modified = stats?.contentModificationDate ?? known[link.sessionID]?.lastActive ?? started
                // Two tabs on one session: it runs if either does.
                let was = next[link.sessionID]
                next[link.sessionID] = LinkOnlyFacts(running: running || was?.running == true, started: started,
                                                     lastActive: max(modified, was?.lastActive ?? .distantPast))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.checkingLinks = false
                    guard self.active, self.linkFacts != next else { return }
                    self.linkFacts = next
                    self.queueRebuild(readFiles: false)
                }
            }
        }
    }

    // MARK: PRs

    private static func prKey(repo: String?, branch: String) -> String { (repo ?? "") + "\n" + branch }

    /// `gh pr view` for the branches `PRLookups` says are due, at most `prSlots` at a time. Each finished lookup starts
    /// the next one due, so a board that stays quiet still works through every branch. gh that can't answer changes
    /// nothing: the card keeps what it knew, and the branch is asked again at the normal rate.
    private func lookUpPRs() {
        guard level == .full else { return }
        var entries: [String: BoardEntry] = [:]
        var candidates: [PRLookups.Candidate] = []
        for entry in prCandidates where BoardEntries.wantsPR(branch: entry.branch) {
            guard let branch = entry.branch else { continue }
            let key = Self.prKey(repo: entry.repo ?? entry.main, branch: branch)
            if entries[key] == nil { entries[key] = entry }
            candidates.append(PRLookups.Candidate(key: key, live: entry.live))
        }
        while prRunning < Self.prSlots, let next = PRLookups.next(candidates, looked: prLooked, now: Date()),
              let entry = entries[next.key], let branch = entry.branch {
            prLooked[next.key] = Date()
            // A single `stat` per looked-up branch.
            guard let folder = [entry.worktree, entry.main, entry.cwd].compactMap({ $0 })
                .first(where: { FileManager.default.fileExists(atPath: $0) }) else { continue }
            prRunning += 1
            let timeout = Self.prTimeout
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = ProofPR.lookup(branch: branch, folder: folder, timeout: timeout)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.prRunning -= 1
                        guard self.active else { return }
                        if case .success(let info) = result {
                            let found = info.map { BoardPR(number: $0.number, merged: $0.merged, checks: $0.checks) }
                            if self.prs[next.key] != found {
                                self.prs[next.key] = found
                                self.queueRebuild(readFiles: false)
                            }
                        }
                        self.lookUpPRs()
                    }
                }
            }
        }
    }
}
