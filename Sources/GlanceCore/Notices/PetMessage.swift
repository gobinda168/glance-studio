import Foundation

/// A message and the pet (spec 2026-12-23-tasks-board-design.md §6): which notices it brings, the line it says, and what
/// the user's words mean at each step. Only `.send` sends, and only the words on screen.
public enum PetMessage {
  public enum Step: Equatable, Sendable { case arrive, thinking, explain, draft, sent }

  public enum Meaning: Equatable, Sendable {
    case explain, later, send
    /// "Don't send it."
    case hold
    /// About sending, but not a clear yes to what's on screen: ask again.
    case again
    case unclear
    /// The answer to draft, or the change to make.
    case words(String)
  }

  /// Someone wrote or asked, and an answer can go back.
  public static func takes(_ notice: Notice) -> Bool {
    guard notice.actions == nil, notice.target != .none else { return false }
    switch notice.kind {
    case .slackDM, .slackMention, .slackThread, .slackChannel, .githubReviewRequested, .githubMention, .githubComment,
      .githubAssigned: return true
    default: return false
    }
  }

  // MARK: What the pet says first, from the notice alone

  public static func line(for notice: Notice, more: Int = 0) -> String {
    let who = notice.people.first
    let subject = notice.meta["subject"].map(spoken).flatMap { $0.isEmpty ? nil : $0 }
    var line: String
    switch notice.kind {
    case .githubReviewRequested: line = "You were asked to review a pull request" + (subject.map { ", called \($0)" } ?? "") + "."
    case .githubAssigned: line = "You were assigned " + (subject ?? "something on GitHub") + "."
    case .githubMention: line = said("\(who ?? "Someone") mentioned you on " + (subject ?? "GitHub"), notice, by: who)
    case .githubComment: line = said("\(who ?? "Someone") commented on " + (subject ?? "GitHub"), notice, by: who)
    default:
      let place = notice.place.flatMap { $0.hasPrefix("#") ? $0.dropFirst().replacingOccurrences(of: "-", with: " ") : nil }
      line = said((who ?? "Someone") + (place.map { " wrote in the \($0) channel" } ?? " messaged you"), notice, by: "")
    }
    if more > 0 { line += " And \(more) more \(more == 1 ? "message" : "messages")." }
    return line
  }

  /// With the message's first question, else its first sentence.
  private static func said(_ start: String, _ notice: Notice, by who: String?) -> String {
    let text = spoken(notice.preview)
    guard who != nil, !text.isEmpty else { return start + "." }
    var sentences: [String] = []
    text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { part, _, _, _ in
      if let part = part?.trimmingCharacters(in: .whitespaces), !part.isEmpty { sentences.append(part) }
    }
    let question = sentences.first { $0.hasSuffix("?") }
    guard var words = question ?? sentences.first else { return start + "." }
    if words.count > 140 { words = words.prefix(140).split(separator: " ").dropLast().joined(separator: " ") + "…" }
    if !".?!…".contains(words.last!) { words += "." }
    return start + (question == nil ? ": " : ", asking: ") + words
  }

  private static func spoken(_ text: String) -> String {
    text.replacing(#/https?://\S+/#, with: "a link").replacing(#/[`*_~]/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // MARK: What the user meant

  private static let yes: Set = ["yes", "yeah", "yep", "sure", "okay", "ok"]
  private static let explain: Set = ["explain", "explain it", "yes explain", "yes explain it", "go ahead"]
  private static let later: Set = ["later", "not now", "cancel", "never mind", "nevermind", "stop"]
  private static let send: Set = ["send", "send it", "send it now", "yes send it", "yes send"]
  private static let no: Set = ["no", "nope", "don't", "dont", "don't send", "don't send it", "dont send it", "do not send it", "no don't send it"]

  /// Matched on the whole utterance. `asked`: "Shall I send it?" was the last thing said about exactly this draft; only
  /// then is a bare yes a send. `SpokenAnswer` is looser ("okay, make it shorter" is a yes there).
  public static func meaning(_ text: String, step: Step, asked: Bool) -> Meaning {
    let said = plain(text)
    guard !said.isEmpty else { return .unclear }
    switch step {
    case .arrive:
      if explain.contains(said) || yes.contains(said) { return .explain }
      return later.contains(said) || no.contains(said) ? .later : .unclear
    // "No" can be the answer to give.
    case .explain: return later.contains(said) ? .later : .words(text.trimmingCharacters(in: .whitespacesAndNewlines))
    case .draft:
      if send.contains(said) { return .send }
      if yes.contains(said) { return asked ? .send : .again }
      if no.contains(said) || later.contains(said) { return .hold }
      let words = said.split(separator: " ")
      if words.count <= 6, words.contains(where: { $0.hasPrefix("send") }) { return .again } // "send it tomorrow"
      return .words(text.trimmingCharacters(in: .whitespacesAndNewlines))
    case .thinking, .sent: return .unclear
    }
  }

  private static func plain(_ text: String) -> String {
    var words = SpokenAnswer.normalize(text).split(separator: " ").map(String.init)
    while let first = words.first, ["um", "uh"].contains(first), words.count > 1 { words.removeFirst() }
    if words.count > 1, words.last == "please" { words.removeLast() }
    return words.joined(separator: " ")
  }
}
