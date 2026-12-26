import Foundation

/// Hyperviz's calm page (specs 2026-12-24-calm-hyperviz-design.md §A, 2026-12-25-hyperviz-live-page-design.md §2): of each turn the
/// question, one line of work that opens to every step, then Claude's last words. Nothing is left out without a line that brings
/// it back, and the line and the answer have their place from a turn's first second, so nothing moves when they fill.
public enum CalmTurns {
  public struct Work: Equatable, Sendable {
    /// What `open` holds: the turn's first block.
    public var key: String
    /// What was done, or what Claude does right now.
    public var words: String
    /// Claude is on this turn.
    public var live: Bool
    public var open: Bool
    /// The blocks behind the line.
    public var blocks: [String]
    public var stages: [Peek.Step]
    public var started: Date?, ended: Date?
  }
  public enum Item: Equatable, Sendable, Identifiable {
    case block(TimelineBlock)
    case work(Work)
    /// Claude's last words of a turn; no row while there are none. Its place on the page is the turn's, not the row's.
    case answer(Work, row: TimelineRow?)

    public var id: String {
      switch self {
      case .block(let block): block.id
      case .work(let work): "work-" + work.key
      case .answer(let work, _): "answer-" + work.key
      }
    }
  }
  public struct Page: Equatable, Sendable {
    public var items: [Item] = []
    /// Where the newest question begins in `items`. The page opens there; the earlier ones are above it.
    public var newest = 0
    /// The newest question and the newest answer, by their blocks.
    public var ask: String?, reply: String?
    /// When the newest question was asked.
    public var since: Date?
    public init() {}

    /// Where a reply stands on the page.
    public func item(ofReply id: String) -> String? {
      items.first { if case .answer(_, let row) = $0 { row?.id == id } else { false } }?.id
    }
  }

  /// `ended`: the replies that ended a turn. A background task's result starts another with no row of its own, and the
  /// answer before it must stay. `working`: Claude is on the last turn. `next`: the tool whose call it writes. `pr`: the session's.
  public static func page(_ blocks: [TimelineBlock], ended: Set<String>, open: Set<String>, checks: [ProofCheckRun],
                          working: Bool = false, next: TimelineRow? = nil, pr: BoardPR? = nil) -> Page {
    var turns: [Turn] = [Turn()]
    for block in blocks {
      if case .row(let row) = block, row.startsTurn { turns.append(Turn(head: row)); continue }
      turns[turns.count - 1].body.append(block)
      if ended.contains(block.id) { turns.append(Turn()) }
    }
    turns.removeAll { $0.head == nil && $0.body.isEmpty }

    var page = Page(), from = 0
    let asks = turns.indices.filter { turns[$0].isAsk }
    if let last = asks.last {
      page.ask = turns[last].head?.id
      // A message sent while Claude worked belongs with the question before it.
      let answered = turns[..<last].lastIndex { $0.body.last.map { ended.contains($0.id) } ?? false }
      from = asks.first { $0 > answered ?? -1 } ?? last
      page.since = turns[from].head?.time
    }
    for index in turns.indices {
      if index == from { page.newest = page.items.count }
      let turn = turns[index], isLast = index == turns.count - 1, live = working && isLast
      if let head = turn.head { page.items.append(.block(.row(head))) }
      guard let key = turn.head?.id ?? turn.body.first?.id, live || !turn.body.isEmpty else { continue }
      let reply = turn.body.lastIndex { if case .row(let row) = $0 { row.isReply } else { false } }
      let steps = turn.body.indices.filter { $0 != reply }.map { turn.body[$0] }
      let all = turn.body.flatMap(rows) + (live ? [next].compactMap { $0 } : []), isOpen = open.contains(key) && !steps.isEmpty
      let stages = TurnStages.steps(all, checks: checks, working: live, pr: isLast ? pr : nil)
      let work = Work(key: key, words: live ? now(all) : words(steps, checks: checks), live: live, open: isOpen, blocks: steps.map(\.id),
                      stages: stages, started: turn.head?.time ?? all.first?.time, ended: all.last?.time)
      page.items.append(.work(work))
      if isOpen { page.items += steps.map(Item.block) }
      if let reply, case .row(let row) = turn.body[reply] {
        page.items.append(.answer(work, row: row))
        page.reply = row.id
      } else {
        page.items.append(.answer(work, row: nil))
      }
    }
    return page
  }

  private struct Turn {
    var head: TimelineRow?
    var body: [TimelineBlock] = []
    var isAsk: Bool { if case .user? = head?.kind { true } else { false } }
  }

  // MARK: The line's words

  /// What runs now, the newest first; between two tools Claude thinks.
  private static func now(_ rows: [TimelineRow]) -> String {
    for row in rows.reversed() {
      if case .tool(let name, let kind, nil, _) = row.kind { return TurnStages.words(kind, name: name) }
    }
    return "Thinking"
  }

  /// "2 checks passed, read 2 files, ran 1 command". Only checks Glance recorded count as checks. How many files of code changed
  /// stands with the marks, so it is said only when nothing else is.
  static func words(_ steps: [TimelineBlock], checks: [ProofCheckRun]) -> String {
    let rows = steps.flatMap(rows)
    var files = Set<String>(), code = Set<String>(), reads = Set<String>(), commands = 0, agents = 0, tools = 0, messages = 0
    var ran = WorkRecord(session: "", updated: .distantPast)
    let known = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    for row in rows {
      if row.isReply { messages += 1 }
      guard case .tool(_, let kind, let result, let denied) = row.kind else { continue }
      tools += 1
      guard !denied else { continue }
      switch kind {
      case .edit(let path, _), .write(let path, _): if result?.isError != true { if TurnStages.isCode(path) { code.insert(path) } else { files.insert(path) } }
      case .bash: if let run = known[row.id] { ran.checks.append(run) } else { commands += 1 }
      case .task: agents += 1
      case .read(let path): reads.insert(path)
      default: break
      }
    }
    let results = ProofReview.latestRuns(ran), failed = results.filter { !$0.ok }.count
    var parts: [String] = []
    if !files.isEmpty { parts.append("changed \(count(files.count, "file"))") }
    if !results.isEmpty {
      parts.append(failed == 0 ? "\(count(results.count, "check")) passed" : failed == results.count ? "\(count(failed, "check")) failed"
                   : "\(failed) of \(count(results.count, "check")) failed")
    }
    if !reads.isEmpty { parts.append("read \(count(reads.count, "file"))") }
    if commands > 0 { parts.append("ran \(count(commands, "command"))") }
    if agents > 0 { parts.append("used \(count(agents, "agent"))") }
    if parts.isEmpty {
      parts = [!code.isEmpty ? "changed \(count(code.count, "file"))" : tools > 0 ? count(tools, "step")
               : messages > 0 ? count(messages, "earlier message") : steps.isEmpty ? "answered" : "context compacted"]
    }
    let text = parts.joined(separator: ", ")
    return text.prefix(1).uppercased() + text.dropFirst()
  }

  private static func rows(_ block: TimelineBlock) -> [TimelineRow] {
    switch block {
    case .row(let row): [row]
    case .group(_, _, let rows): rows
    case .task(let row, let children): [row] + children.flatMap(rows)
    }
  }

  private static func count(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }

  // MARK: Around the answer

  /// The first paragraph stands out when it is one short line, as the short style asks for.
  static let headline = 140

  public static func hasHeadline(_ blocks: [Block]) -> Bool {
    guard let first = blocks.first, first.kind == .paragraph else { return false }
    return first.markdown.count <= headline && !first.markdown.contains("\n")
  }

  /// At most two pictures taken since `since`: the ones marked as the outcome first, then the newest.
  public static func pictures(_ captures: [ProofCapture], since: Date?) -> [ProofCapture] {
    guard let since else { return [] }
    let shots = captures.filter { $0.kind == .screenshot && $0.at >= since }.sorted { $0.at > $1.at }
    return Array((shots.filter { $0.purpose == .outcome } + shots.filter { $0.purpose != .outcome }).prefix(2))
  }
}

public extension TimelineRow {
  /// A message or a command of the user's. Unlike `ExplainerTurns.isBoundary` not a compaction, which happens in the middle of a turn.
  var startsTurn: Bool {
    guard parent == nil else { return false }
    switch kind {
    case .user, .command: return true
    case .prose, .tool, .compact: return false
    }
  }
}
