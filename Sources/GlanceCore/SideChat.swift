import Foundation

/// Questions about a session, asked beside it (spec 2026-12-24-calm-hyperviz-design.md §C): `claude -p` on a copy of the
/// session that is never saved. It reads files and changes nothing, and the session doesn't hear of it.
public enum SideChat {
  public static let rules = """
    You are a copy of the session above, opened beside it to answer the user's questions about it. The session itself goes on \
    without you and doesn't see this. You can read files, but change nothing and run nothing.
    """

  /// What the session does while the question is asked. The transcript can't tell a running command from one that waits for a yes.
  public enum State: Sendable { case working, prompting, waiting }

  /// Before the first question to a copy. As a system prompt alone these were mostly ignored after a long session, and the
  /// copy took a command that was still running for a stopped one.
  static func note(state: State) -> String {
    let now = switch state {
    case .working: "The session is working right now: a last step that looks interrupted or has no result is still running there."
    case .prompting: "The session is waiting for the user to answer a prompt about its last step, which has not run yet, whatever its result says."
    case .waiting: "The session is waiting for the user."
    }
    return """
      [Asked beside the session, to you, its copy. \(now) Answer in at most three short sentences of everyday words, the answer \
      first, and say so when you don't know. Where a picture says it better, add one `flow` block: a row per line, 2 to 4 boxes \
      of at most 5 words, like `Now: Tab A refreshes → Token lives 10 s → Both stay in ✓`. Don't do the session's work: when I \
      want something done, write only the text of the message I can send to it: no lead-in, no quotes, no code marks around it. Write more only when I ask for more.]
      """
  }

  /// `transcript`: the session's file. By its path it is found from any folder.
  public static func arguments(transcript: String) -> [String] {
    InlineAsk.arguments(rules: rules) + ["--resume", transcript, "--fork-session"]
  }
}

/// What was asked and answered beside one session.
public struct SideTalk: Equatable, Sendable {
  public struct Turn: Equatable, Identifiable, Sendable {
    public let id: Int
    public let question: String
    public var answer = ""
    /// What Claude does before it answers.
    public var doing: String?
    public var failure: String?
    public var isOver = false
  }

  public private(set) var turns: [Turn] = []

  public init() {}

  public var isBusy: Bool { turns.last.map { !$0.isOver } ?? false }

  /// False for an empty question, or while the last one is being answered.
  public mutating func ask(_ text: String) -> Bool {
    let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !question.isEmpty, !isBusy else { return false }
    turns.append(Turn(id: turns.count, question: question))
    return true
  }

  public mutating func receive(_ event: InlineAsk.Event) {
    guard isBusy, let last = turns.indices.last else { return }
    turns[last].doing = nil
    switch event {
    case .text(let more): turns[last].answer += more
    case .tool(let label): turns[last].doing = label
    case .done: turns[last].isOver = true
    case .failed(let why): (turns[last].failure, turns[last].isOver) = (why, true)
    }
  }

  public mutating func stop() {
    guard isBusy, let last = turns.indices.last else { return }
    (turns[last].doing, turns[last].isOver) = (nil, true)
  }

  /// The first message to a new copy of the session: it knows nothing of what was said here.
  public func message(_ question: String, state: SideChat.State) -> String {
    let earlier = turns.filter { $0.isOver && $0.failure == nil && !$0.answer.isEmpty }
    let note = SideChat.note(state: state) + "\n\n"
    guard !earlier.isEmpty else { return note + question }
    return note + "Earlier in this side conversation:\n\n" + earlier.map { "I asked: \($0.question)\nYou answered: \($0.answer)\n\n" }.joined() + "Now I ask: \(question)"
  }
}
