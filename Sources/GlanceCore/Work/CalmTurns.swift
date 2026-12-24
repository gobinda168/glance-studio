import Foundation

/// Hyperviz's calm page (spec 2026-12-24-calm-hyperviz-design.md §A): of each turn the question and Claude's last words, then one
/// line that says what was done and opens to every step. Nothing is left out without a line that brings it back.
public enum CalmTurns {
  public struct Steps: Equatable, Sendable {
    /// What `open` holds: the turn's first block.
    public var key: String
    public var words: String
    public var open: Bool
    /// The blocks behind the line.
    public var blocks: [String]
  }
  public enum Item: Equatable, Sendable, Identifiable {
    case block(TimelineBlock)
    case steps(Steps)
    case earlier(Int)

    public var id: String {
      switch self {
      case .block(let block): block.id
      case .steps(let steps): "steps-" + steps.key
      case .earlier: "earlier"
      }
    }
  }
  public struct Page: Equatable, Sendable {
    public var items: [Item] = []
    /// The newest question and the newest answer, by their blocks.
    public var ask: String?, reply: String?
    /// When the turns that show began.
    public var since: Date?
    public init() {}
  }

  /// `ended`: the replies that ended a turn. A background task's result starts another with no row of its own, and the
  /// answer before it must stay.
  public static func page(_ blocks: [TimelineBlock], ended: Set<String>, open: Set<String>, earlier: Bool, checks: [ProofCheckRun]) -> Page {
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
      let before = asks.filter { $0 < from }.count
      if earlier || before == 0 { from = 0 } else { page.items.append(.earlier(before)) }
    }
    for turn in turns[from...] {
      if let head = turn.head { page.items.append(.block(.row(head))) }
      let reply = turn.body.lastIndex { if case .row(let row) = $0 { row.isReply } else { false } }
      if let reply { page.items.append(.block(turn.body[reply])); page.reply = turn.body[reply].id }
      let steps = turn.body.indices.filter { $0 != reply }.map { turn.body[$0] }
      guard let first = turn.head?.id ?? turn.body.first?.id, !steps.isEmpty else { continue }
      let isOpen = open.contains(first)
      page.items.append(.steps(Steps(key: first, words: words(steps, checks: checks), open: isOpen, blocks: steps.map(\.id))))
      if isOpen { page.items += steps.map(Item.block) }
    }
    return page
  }

  private struct Turn {
    var head: TimelineRow?
    var body: [TimelineBlock] = []
    var isAsk: Bool { if case .user? = head?.kind { true } else { false } }
  }

  // MARK: The line's words

  /// "Changed 3 files, 2 checks passed, ran 1 command". Only checks Glance recorded count as checks.
  static func words(_ steps: [TimelineBlock], checks: [ProofCheckRun]) -> String {
    let rows = steps.flatMap(rows)
    var files = Set<String>(), reads = Set<String>(), commands = 0, agents = 0, tools = 0, messages = 0, readings = 0
    var ran = WorkRecord(session: "", updated: .distantPast)
    let known = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    for row in rows {
      if row.isReply { messages += 1 }
      guard case .tool(_, let kind, let result, let denied) = row.kind else { continue }
      tools += 1
      guard !denied else { continue }
      switch kind {
      case .edit(let path, _), .write(let path, _): if result?.isError != true { files.insert(path) }
      case .bash: if let run = known[row.id] { ran.checks.append(run) } else { commands += 1 }
      case .task: agents += 1
      case .read(let path): reads.insert(path); readings += 1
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
    if commands > 0 { parts.append("ran \(count(commands, "command"))") }
    if agents > 0 { parts.append("used \(count(agents, "agent"))") }
    if parts.isEmpty {
      parts = [tools > 0 ? readings == tools ? "read \(count(reads.count, "file"))" : count(tools, "step")
               : messages > 0 ? count(messages, "earlier message") : "context compacted"]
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
  public static func hasHeadline(_ blocks: [Block]) -> Bool {
    guard let first = blocks.first, first.kind == .paragraph else { return false }
    return first.markdown.count <= 140 && !first.markdown.contains("\n")
  }

  /// At most two pictures taken since `since`: the ones marked as the outcome first, then the newest.
  public static func pictures(_ captures: [ProofCapture], since: Date?) -> [ProofCapture] {
    guard let since else { return [] }
    let shots = captures.filter { $0.kind == .screenshot && $0.at >= since }.sorted { $0.at > $1.at }
    return Array((shots.filter { $0.purpose == .outcome } + shots.filter { $0.purpose != .outcome }).prefix(2))
  }
}

private extension TimelineRow {
  /// A message or a command of the user's. Unlike `ExplainerTurns.isBoundary` not a compaction, which happens in the middle of a turn.
  var startsTurn: Bool {
    guard parent == nil else { return false }
    switch kind {
    case .user, .command: return true
    case .prose, .tool, .compact: return false
    }
  }
}
