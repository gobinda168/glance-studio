import Foundation

/// A Claude session on a task: Claude's session id, and the clearer name the user accepted for it.
public struct TaskSession: Codable, Equatable, Sendable {
  public var id: String
  public var name: String?
  public init(id: String, name: String? = nil) { self.id = id; self.name = name }
}

/// What the board keeps beside a to-do (`Captures/tasks.json`, by the to-do's id). Never in `todos.json`: an older Glance
/// drops fields it doesn't know when it saves that file.
public struct TaskInfo: Codable, Equatable, Sendable {
  public var sessions: [TaskSession]
  /// The repository's main checkout.
  public var project: String?
  public var doneAt: Date?
  /// The ticket it was made from (`Ticket.id`).
  public var ticket: String?

  public init(sessions: [TaskSession] = [], project: String? = nil, doneAt: Date? = nil, ticket: String? = nil) {
    self.sessions = sessions; self.project = project; self.doneAt = doneAt; self.ticket = ticket
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessions = try c.decodeIfPresent([TaskSession].self, forKey: .sessions) ?? []
    project = try c.decodeIfPresent(String.self, forKey: .project)
    doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
    ticket = try c.decodeIfPresent(String.self, forKey: .ticket)
  }
}

/// The tasks board's columns (spec 2026-12-23-tasks-board-design.md §1). Worked out, never stored.
public enum TaskLane: String, CaseIterable, Sendable {
  case inbox, needsYou, working, ready, done
  public var title: String {
    switch self {
    case .inbox: "Inbox"
    case .needsYou: "Needs you"
    case .working: "Working"
    case .ready: "Ready"
    case .done: "Done"
    }
  }
}

/// What one session, or a task, asks of the user. A lower rank is more urgent.
public struct TaskNeed: Equatable, Sendable {
  public var lane: TaskLane
  public var rank: Int
  public var why: String
  public init(lane: TaskLane, rank: Int, why: String) { self.lane = lane; self.rank = rank; self.why = why }
}

/// What the board has read about a session besides its card. A live session without facts hasn't been read yet.
public struct SessionFacts: Equatable, Sendable {
  public enum Asking: Equatable, Sendable { case permission, question, plan }
  /// The dialog on its screen.
  public var asking: Asking?
  /// What the dialog on its screen asks, in one line.
  public var ask: String?
  /// The first line of Claude's last prose, and of the user's last message and when it was sent.
  public var claudeSaid: String?
  /// Claude's last prose, its end when it is long: that is where it asks.
  public var message: String?
  public var userAsked: String?
  public var userAt: Date?
  /// Its first open pending item.
  public var next: String?
  /// When its latest failing check ran.
  public var failedAt: Date?
  /// A Claude app session's own word on where it stands, what it waits for, and when its last turn ended.
  public var standing: ClaudeAppSession.Standing?
  public var needs: String?
  public var turnEnded: Date?

  public init(asking: Asking? = nil, claudeSaid: String? = nil, userAsked: String? = nil, userAt: Date? = nil, next: String? = nil,
              failedAt: Date? = nil) {
    self.asking = asking; self.claudeSaid = claudeSaid; self.userAsked = userAsked; self.userAt = userAt; self.next = next
    self.failedAt = failedAt
  }

  public init(_ timeline: SessionTimeline) {
    self.init()
    for row in timeline.rows.reversed() where row.parent == nil {
      switch row.kind {
      case .prose(let markdown) where claudeSaid == nil:
        claudeSaid = Self.plainLine(markdown)
        // Scrubbed before the cut: half a token would slip past the filter later.
        if message == nil { message = markdown.count > Self.messageLimit ? "…" + SecretFilter.redact(markdown).suffix(Self.messageLimit) : markdown }
      case .user(let text, _) where userAt == nil && userAsked == nil:
        userAsked = Self.plainLine(SessionName.clean(RecapText.typedText(text)))
        userAt = row.time
      default: break
      }
      if claudeSaid != nil, userAsked != nil { return }
    }
  }

  static let messageLimit = 4000

  /// The app's word goes first; a session at rest isn't followed, and has nothing else.
  public mutating func add(_ app: ClaudeAppSession) {
    standing = app.standing
    needs = app.needs
    turnEnded = app.turnEnded
    claudeSaid = app.detail ?? claudeSaid
    userAt = app.userAt ?? userAt
  }

  /// The first line with words in it: code blocks and Markdown marks left out, at most 200 characters.
  static func plainLine(_ markdown: String) -> String? {
    var inCode = false
    for raw in markdown.split(separator: "\n", omittingEmptySubsequences: true) {
      if raw.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle(); continue }
      if inCode { continue }
      let line = raw.filter { !"*`".contains($0) }.drop { " \t#->".contains($0) }.trimmingCharacters(in: .whitespaces)
      if !line.isEmpty { return String(line.prefix(200)) }
    }
    return nil
  }
}

/// Where the user left off on a task, from what Glance already holds.
public struct TaskLeft: Equatable, Sendable {
  public var label: String
  public var text: String
  public init(label: String, text: String) { self.label = label; self.text = text }
}

/// A task with its sessions, or a session no task has.
public struct TaskCard: Equatable, Identifiable, Sendable {
  /// The to-do's id, or `session:<id>`.
  public var id: String
  public var todo: Captures.Todo?
  public var title: String
  /// The main checkout's path, when the task has one, and the name the board shows.
  public var project: String?
  public var projectName: String?
  /// The most urgent first.
  public var sessions: [BoardCard]
  public var need: TaskNeed
  public var left: TaskLeft?
  public var doneAt: Date?

  public var top: BoardCard? { sessions.first }
  public var lane: TaskLane { need.lane }
  public var why: String { need.why }
  /// Answered and over in the Claude app, and on no task: a line under Ready, folded, and not counted as open.
  public var isFinished: Bool { todo == nil && need.lane == .ready && need.rank == TaskBoard.finishedRank }
  public var isFailing: Bool { need.lane == .needsYou && need.rank == 1 }

  public static func key(session: String) -> String { "session:" + session }
}

/// Whose sessions the board shows. The user's own tasks show in every view; it's the sessions no task has that are chosen.
public enum BoardSource: String, CaseIterable, Sendable {
  /// All but the Claude app's: one in another terminal, or over, counts as Glance's.
  case glance, claudeApp, all

  public var title: String {
    switch self {
    case .glance: "Glance"
    case .claudeApp: "Claude app"
    case .all: "Both"
    }
  }

  public func shows(_ card: TaskCard) -> Bool {
    guard self != .all, card.todo == nil else { return true }
    if case .claudeApp = card.top?.place { return self == .claudeApp }
    return self == .glance
  }

  /// What the pet and the Needs you panel speak up for: a prompt in Glance always, whatever the board shows.
  public func calls(_ card: TaskCard) -> Bool { self != .glance || shows(card) }
}

public enum TaskBoard {
  /// The filter and the side bar's row for tasks with no project. A project's name is never empty.
  public static let noProject = ""

  // MARK: Lanes

  /// What a session asks of the user; the first match wins. Working beats a failed check, as Claude is already on it, and
  /// an idle session is the user's turn, so an answer never sits in Done.
  static let finishedRank = 8
  static let firstMessage = "Ready for a first message"

  public static func need(_ card: BoardCard, facts: SessionFacts?) -> TaskNeed {
    if card.isWaiting {
      let why = switch facts?.asking {
      case .question: "Has a question"
      case .plan: "Plan to approve"
      default: "Needs permission"
      }
      return TaskNeed(lane: .needsYou, rank: 0, why: why)
    }
    switch card.state {
    case .tool(let tool): return TaskNeed(lane: .working, rank: 6, why: tool.detail.isEmpty ? tool.name : tool.detail)
    case .thinking: return TaskNeed(lane: .working, rank: 6, why: "Thinking")
    default: break
    }
    if facts?.standing == .blocked, !card.isEnded { return TaskNeed(lane: .needsYou, rank: 2, why: "Waiting on you") }
    if card.pr?.merged == true { return TaskNeed(lane: .done, rank: 9, why: "Merged") }
    if card.isEnded { return TaskNeed(lane: .needsYou, rank: 4, why: "Session ended") }
    if let gap = card.criticalGap { return TaskNeed(lane: .needsYou, rank: 1, why: gap.text) }
    if card.pill == .needsWork { return TaskNeed(lane: .needsYou, rank: 1, why: "Checks failed") }
    if card.pill == .ready { return TaskNeed(lane: .ready, rank: 5, why: "Ready to merge") }
    switch facts?.standing {
    case .reviewReady: return TaskNeed(lane: .ready, rank: 5, why: "Ready to review")
    case .completed: return TaskNeed(lane: .ready, rank: finishedRank, why: "Finished")
    default: break
    }
    if facts == nil, card.transcript != nil { return TaskNeed(lane: .working, rank: 8, why: "Checking") }
    let quiet = facts?.claudeSaid == nil && facts?.userAsked == nil
    return TaskNeed(lane: .needsYou, rank: 3, why: quiet ? firstMessage : "Claude replied")
  }

  /// Every task, then each session no task has.
  public static func cards(todos: [Captures.Todo], info: [String: TaskInfo], sessions: [BoardCard],
                           facts: [String: SessionFacts]) -> [TaskCard] {
    let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var owned = Set<String>()
    let tasks = todos.map { todo in
      let kept = info[todo.id.uuidString] ?? TaskInfo()
      owned.formUnion(kept.sessions.map(\.id))
      return task(todo, info: kept, sessions: kept.sessions.compactMap { link in
        byID[link.id].map { card in
          var card = card
          if let name = link.name { card.title = name }
          return card
        }
      }, facts: facts)
    }
    return tasks + sessions.filter { !owned.contains($0.id) }.map { loose($0, facts: facts[$0.id]) }
  }

  private static func task(_ todo: Captures.Todo, info: TaskInfo, sessions: [BoardCard], facts: [String: SessionFacts]) -> TaskCard {
    let needs = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, need($0, facts: facts[$0.id])) })
    let sorted = sessions.sorted { a, b in
      // Ended sessions count only when nothing on the task is live.
      if a.isEnded != b.isEnded { return b.isEnded }
      return comesFirst(needs[a.id]!.rank, a.activity, a.id, needs[b.id]!.rank, b.activity, b.id)
    }
    let words = SessionName.clean(todo.text)
    var card = TaskCard(id: todo.id.uuidString, todo: todo, title: words.isEmpty ? todo.text : words, project: info.project,
                        projectName: info.project.map(name(ofProject:)) ?? sorted.first?.project, sessions: sorted,
                        need: TaskNeed(lane: .done, rank: 9, why: "Done"), left: nil, doneAt: info.doneAt)
    if todo.done {
      if let top = sorted.first(where: { returns($0, needs[$0.id]!, facts: facts[$0.id], doneAt: info.doneAt) }) {
        card.need = needs[top.id]!
        card.sessions = [top] + sorted.filter { $0.id != top.id }
      }
    } else if let top = sorted.first {
      card.need = needs[top.id]!
    } else if !info.sessions.isEmpty {
      card.need = TaskNeed(lane: .needsYou, rank: 4, why: "Session ended")
    } else if todo.status == .doing {
      card.need = TaskNeed(lane: .working, rank: 7, why: "You're on it")
    } else {
      card.need = TaskNeed(lane: .inbox, rank: 8, why: "Not started")
    }
    card.left = left(card, facts: facts)
    return card
  }

  private static func loose(_ session: BoardCard, facts: SessionFacts?) -> TaskCard {
    var need = need(session, facts: facts)
    if session.isEnded, need.lane != .done { need = TaskNeed(lane: .done, rank: 9, why: "Ended") }
    var card = TaskCard(id: TaskCard.key(session: session.id), todo: nil, title: session.title, project: nil,
                        projectName: session.project, sessions: [session], need: need, left: nil, doneAt: nil)
    card.left = left(card, facts: facts.map { [session.id: $0] } ?? [:])
    return card
  }

  /// Done must not hide new work: a prompt always, else only what happened after the task was marked done.
  private static func returns(_ card: BoardCard, _ need: TaskNeed, facts: SessionFacts?, doneAt: Date?) -> Bool {
    if card.isEnded { return false }
    if need.rank == 0 { return true }
    guard let doneAt, let facts else { return false }
    if need.rank == 2, let at = facts.turnEnded, at > doneAt { return true }
    if let at = facts.userAt, at > doneAt { return need.lane != .done }
    return need.rank == 1 && facts.failedAt.map { $0 > doneAt } == true
  }

  private static func left(_ card: TaskCard, facts: [String: SessionFacts]) -> TaskLeft? {
    let top = card.top.flatMap { facts[$0.id] }
    if card.need.rank == 0, let ask = top?.ask { return TaskLeft(label: "Asks", text: ask) }
    if card.need.rank == 2, let needs = top?.needs { return TaskLeft(label: "Needs", text: needs) }
    if top?.standing != nil, let said = top?.claudeSaid { return TaskLeft(label: "Claude", text: said) }
    if card.why == "Claude replied", let said = top?.claudeSaid { return TaskLeft(label: "Claude", text: said) }
    if let next = card.sessions.lazy.compactMap({ facts[$0.id]?.next }).first ?? card.todo?.subitems.first(where: { !$0.done })?.text {
      return TaskLeft(label: "Next", text: next)
    }
    if let asked = top?.userAsked, asked != card.title { return TaskLeft(label: "You asked", text: asked) }
    return card.todo.flatMap { SessionFacts.plainLine($0.notes) }.map { TaskLeft(label: "Notes", text: $0) }
  }

  // MARK: Order

  /// By rank; of two prompts the longest waiting first, so a new one never slides in under the pointer; else the latest.
  private static func comesFirst(_ rankA: Int, _ atA: Date, _ idA: String, _ rankB: Int, _ atB: Date, _ idB: String) -> Bool {
    if rankA != rankB { return rankA < rankB }
    if atA != atB { return rankA == 0 ? atA < atB : atA > atB }
    return idA < idB
  }

  public static func ordered(_ cards: [TaskCard], in lane: TaskLane, now: Date = Date()) -> [TaskCard] {
    let list = cards.filter { $0.lane == lane }
    guard lane != .inbox else { return list.sorted { inboxKey($0, now) < inboxKey($1, now) } }
    func at(_ card: TaskCard) -> Date { (lane == .done ? card.doneAt : nil) ?? card.top?.activity ?? card.todo?.created ?? .distantPast }
    return list.sorted { comesFirst($0.need.rank, at($0), $0.id, $1.need.rank, at($1), $1.id) }
  }

  /// Due by today, then by priority, then the newest.
  private static func inboxKey(_ card: TaskCard, _ now: Date) -> (Int, Int, Double, String) {
    let due = card.todo?.due.map { Calendar.current.startOfDay(for: $0) <= Calendar.current.startOfDay(for: now) } ?? false
    let priority = switch card.todo?.priority { case .high: 0; case .medium: 1; case .low: 2; default: 3 }
    return (due ? 0 : 1, priority, -(card.todo?.created.timeIntervalSince1970 ?? 0), card.id)
  }

  // MARK: Projects and search

  public static func name(ofProject path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }

  /// The open tasks' projects, A to Z, the ones with none last.
  public static func projects(_ cards: [TaskCard]) -> [(name: String, count: Int)] {
    Dictionary(grouping: cards.filter { $0.lane != .done && !$0.isFinished }, by: { $0.projectName ?? noProject }).map { ($0.key, $0.value.count) }
      .sorted { $0.name == noProject ? false : $1.name == noProject ? true : $0.name < $1.name }
  }

  public static func filtered(_ cards: [TaskCard], by filter: String?) -> [TaskCard] {
    guard let filter else { return cards }
    return cards.filter { ($0.projectName ?? noProject) == filter }
  }

  /// The filter, or nil once no card has that project any more.
  public static func keeping(filter: String?, in cards: [TaskCard]) -> String? {
    filter.flatMap { filtered(cards, by: $0).isEmpty ? nil : $0 }
  }

  public static func search(_ text: String, in cards: [TaskCard]) -> [TaskCard] {
    let query = text.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return cards }
    return cards.filter { card in
      ([card.title, card.projectName, card.left?.text, card.why] + card.sessions.flatMap { [$0.branch, $0.title] })
        .contains { $0?.localizedCaseInsensitiveContains(query) == true }
    }
  }

  public static func openSessions(_ cards: [TaskCard]) -> Int { cards.flatMap(\.sessions).filter { !$0.isEnded }.count }

  /// How many live sessions need the user, work, or are ready.
  public static func lanes(_ cards: [TaskCard], facts: [String: SessionFacts]) -> [TaskLane: Int] {
    let live = cards.filter { $0.lane != .done && !$0.isFinished }.flatMap(\.sessions).filter { !$0.isEnded }
    return Dictionary(live.map { (need($0, facts: facts[$0.id]).lane, 1) }, uniquingKeysWith: +).filter { $0.key != .done }
  }

  // MARK: Capture

  /// Typed or pasted text as a task: its first line (a long one: its first sentence) is the title, and when that left
  /// anything out the notes keep all of it.
  public static func split(_ text: String) -> (title: String, notes: String) {
    let all = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let line = String(all.split(separator: "\n", maxSplits: 1).first ?? "").trimmingCharacters(in: .whitespaces)
    var title = line
    if line.count > 110 {
      let sentence = line.range(of: #"^.{20,109}?[.?!](?=\s)"#, options: .regularExpression)
      title = sentence.map { String(line[$0]) } ?? line.prefix(107).trimmingCharacters(in: .whitespaces) + "…"
    }
    return (title, title == all ? "" : all)
  }

  // MARK: Tickets

  /// A task's words for a ticket. The key goes first: the worktree's branch is named after the title and cut short, and
  /// Tickets knows the branch by its key.
  public static func words(for ticket: Ticket) -> (title: String, notes: String) {
    let link = ticket.url.map { ": \($0.absoluteString)" } ?? ""
    return ("\(ticket.key): \(ticket.title)", "Work on this ticket\(link)\nRead it with the tracker tools if you need its details.")
  }

  /// The open task made from a ticket.
  public static func openTask(forTicket ticket: String, todos: [Captures.Todo], info: [String: TaskInfo]) -> UUID? {
    todos.first { !$0.done && info[$0.id.uuidString]?.ticket == ticket }?.id
  }
}

/// Starting Claude on a task. The message goes through a private file, so the line typed into the shell is short whatever
/// its length (a terminal can cut a long line that arrives before the shell is ready).
public enum TaskStart {
  /// The message as `claude` gets it: made safe like any text typed into a terminal, never cut, never read as an option.
  public static func message(_ text: String) -> Result<String, RecapText.Refusal> {
    RecapText.firstMessage(recap: nil, asContext: false, text: text).flatMap { message in
      guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return .failure(RecapText.Refusal(message: "Write what this session should do first."))
      }
      return .success(message.hasPrefix("-") ? " " + message : message)
    }
  }

  public static func command(file: String, channel: Bool) -> String {
    (["claude", "\"$(cat \(AutomationTemplate.shellQuoted(file)))\""] + (channel ? ChannelLaunch.flag : [])).joined(separator: " ")
  }
}
