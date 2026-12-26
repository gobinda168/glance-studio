import Foundation

/// What the column beside the tasks board shows of one session (spec 2026-12-24-command-peek-design.md §1), worked out from
/// what the board already holds.
public enum Peek {
  /// The card, and which of its sessions. Pinned: a more urgent one coming to the top mustn't swap in under the pointer.
  public struct Target: Equatable, Sendable {
    public var card: String
    public var session: String
    public init(card: String, session: String) { self.card = card; self.session = session }
  }

  /// Where it is after the board changed. A session's card gets a new key when it joins a task or is ticked.
  public static func follow(_ target: Target, in cards: [TaskCard]) -> Target? {
    if let card = cards.first(where: { $0.sessions.contains { $0.id == target.session } }) { return Target(card: card.id, session: target.session) }
    return cards.first { $0.id == target.card }?.top.map { Target(card: target.card, session: $0.id) }
  }

  // MARK: Code, Test, PR, Merge

  public struct Step: Equatable, Sendable {
    public enum State: Equatable, Sendable { case none, now, done, bad, yours }
    public var name: String, note: String, state: State
    public init(_ name: String, _ note: String, _ state: State) { self.name = name; self.note = note; self.state = state }
  }

  /// Empty until there is something to say. A step turns only while Claude does that very thing. `files`: the session's uncommitted ones.
  /// `lane`: the session's own; Ready: the merge is the user's to make.
  public static func steps(_ session: BoardCard, files: Int, lane: TaskLane) -> [Step] {
    let pr = session.pr, ready = lane == .ready
    var now: TurnStages.Stage?
    if case .tool(let tool) = session.state { now = TurnStages.stage(of: tool) }
    let checks = session.dots.flatMap(\.checks)
    let passed = checks.filter { $0.result == .passed }.count
    let ran = checks.contains { $0.result != .notRun }
    guard files > 0 || ran || pr != nil || now != nil else { return [] }
    let test: Step.State = checks.contains { $0.result == .failed } ? .bad : ran && passed == checks.count ? .done : .none
    let merged = pr?.merged == true
    var steps = [
      Step("Code", files > 0 ? "\(files) \(files == 1 ? "file" : "files")" : "", files > 0 || pr != nil ? .done : .none),
      Step("Test", ran ? "\(passed) of \(checks.count)" : pr == nil ? "" : "not seen", test),
      Step("PR", pr.map { "#\($0.number)" } ?? "", pr.map { !merged && $0.checks == .failing ? .bad : .done } ?? .none),
      Step("Merge", merged ? "done" : ready ? "your turn" : "", merged ? .done : ready ? .yours : .none),
    ]
    if let now, let index = TurnStages.Stage.allCases.firstIndex(of: now) { steps[index].state = .now }
    return steps
  }

  // MARK: Lines

  public struct Line: Equatable, Sendable {
    public var label: String, text: String, bad: Bool
    public init(label: String, text: String, bad: Bool) { self.label = label; self.text = text; self.bad = bad }
  }

  /// What it runs, what is in the way or was fixed, what it found: the latest of each. `notes` in the order they were written.
  public static func lines(_ session: BoardCard, notes: [ProofNote]) -> [Line] {
    var lines: [Line] = []
    if case .tool(let tool) = session.state { lines.append(Line(label: "Doing", text: tool.detail.isEmpty ? tool.name : tool.detail, bad: false)) }
    func last(_ kind: ProofNote.Kind) -> Int? { notes.lastIndex { $0.kind == kind } }
    let problem = last(.problem), fixed = last(.resolved)
    if let problem, problem > fixed ?? -1 {
      lines.append(Line(label: "Problem", text: notes[problem].text, bad: true))
    } else if let fixed {
      lines.append(Line(label: "Fixed", text: notes[fixed].text, bad: false))
      return lines
    }
    if let found = last(.found) { lines.append(Line(label: "Found", text: notes[found].text, bad: false)) }
    return lines
  }

  /// Claude's last reply, where it is the user's turn and no note says more.
  public static func said(_ session: BoardCard, notes: [ProofNote], facts: SessionFacts?) -> String? {
    guard !session.isWorking, !session.isWaiting, lines(session, notes: notes).isEmpty else { return nil }
    return facts?.needs ?? facts?.message ?? facts?.claudeSaid
  }

  // MARK: Conversation

  public struct Turn: Equatable, Identifiable, Sendable {
    public var id: String, mine: Bool, text: String
  }

  static let turnsKept = 6, turnLimit = 1500

  /// The last few messages, tools and subagents left out.
  public static func turns(_ timeline: SessionTimeline) -> [Turn] {
    var turns: [Turn] = []
    for row in timeline.rows.reversed() where row.parent == nil {
      guard turns.count < turnsKept else { break }
      let turn: (mine: Bool, text: String)? = switch row.kind {
      case .user(let text, _): (true, SessionName.clean(RecapText.typedText(text)))
      case .prose(let markdown): (false, markdown)
      default: nil
      }
      guard let turn, !turn.text.isEmpty else { continue }
      // Scrubbed before the cut: half a token would slip past the filter.
      let text = turn.text.count > turnLimit ? SecretFilter.redact(turn.text).prefix(turnLimit) + "…" : turn.text
      turns.append(Turn(id: row.id, mine: turn.mine, text: text))
    }
    return turns.reversed()
  }

  // MARK: Answers

  /// Yes, Always and No for a permission's answers, and what Always covers in the dialog's words. Nil for any other set:
  /// those are shown in full.
  public static func short(_ labels: [String]) -> (names: [String], always: String?)? {
    var always: String?
    var names: [String] = []
    for label in labels {
      if label == "Yes" || label == "No" {
        names.append(label)
      } else if label.hasPrefix("Yes, "), always == nil {
        let rest = label.dropFirst(5)
        always = String(rest.hasPrefix("and ") ? rest.dropFirst(4) : rest)
        names.append("Always")
      } else {
        return nil
      }
    }
    return names.first == "Yes" && names.last == "No" ? (names, always) : nil
  }
}
