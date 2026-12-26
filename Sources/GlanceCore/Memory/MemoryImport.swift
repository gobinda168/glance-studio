import Foundation

/// What is worth keeping from each source (spec 2026-12-25-agent-memory-design.md, "Collecting"): the words the user and
/// their agents wrote, secrets masked. What the tools put between them is left out. Neither session format is
/// documented, so a line that doesn't fit is skipped.
enum MemoryImport {
  /// More than anyone writes by hand: a pasted log is cut here.
  static let textLimit = 100_000

  /// What tools write in the user's name: a message that starts with one is left out. Other tags stay, because some
  /// noise is better than a lost message.
  private static let injected = [
    "<system-reminder>", "<command-", "<local-command-", "<bash-", "<task-notification", "<wake", "<create-pr-command",
    "[Request interrupted by user", "<EXTERNAL SESSION IMPORTED>",
  ]

  // MARK: Claude Code

  /// A line of a Claude Code session.
  static func claude(line: String, project: (String) -> String?, temporary: String = NSTemporaryDirectory()) -> MemoryItem? {
    guard let entry = object(line),
          !["isMeta", "isSidechain", "isApiErrorMessage"].contains(where: { entry[$0] as? Bool == true }),
          let said = said(in: entry),
          let folder = entry["cwd"] as? String, !JournalTranscripts.isScratch(folder, temporary: temporary),
          let id = entry["uuid"] as? String, let session = entry["sessionId"] as? String,
          let text = written(said.content),
          let time = (entry["timestamp"] as? String).flatMap(JournalTime.parse) else { return nil }
    return MemoryItem(source: .claude, externalID: id, role: said.role, agent: "Claude", project: project(folder),
                      session: session, time: time, text: text)
  }

  /// Who speaks in an entry, and their words: a message, one the user typed while Claude worked (an attachment), or
  /// the answers they picked in a question card (a tool's result).
  private static func said(in entry: [String: Any]) -> (role: MemoryItem.Role, content: Any?)? {
    let message = entry["message"] as? [String: Any]
    func isTheUsers(_ origin: Any?) -> Bool { ((origin as? [String: Any])?["kind"] as? String ?? "human") == "human" }
    switch entry["type"] as? String {
    case "assistant" where message?["model"] as? String != "<synthetic>":
      return (.assistant, message?["content"])
    case "user":
      if let result = entry["toolUseResult"] as? [String: Any], result["questions"] != nil,
         let answers = result["answers"] as? [String: String] {
        return (.user, answers.sorted { $0.key < $1.key }.map { "\($0.key)\nAnswer: \($0.value)" }.joined(separator: "\n"))
      }
      guard isTheUsers(entry["origin"]) else { return nil }
      return (entry["isCompactSummary"] as? Bool == true ? .summary : .user, message?["content"])
    case "attachment":
      guard let queued = entry["attachment"] as? [String: Any], queued["type"] as? String == "queued_command",
            queued["commandMode"] as? String ?? "prompt" == "prompt", isTheUsers(queued["origin"]) else { return nil }
      return (.user, queued["prompt"])
    default:
      return nil
    }
  }

  // MARK: Codex

  /// A Claude session Codex copied, from its list of them. `changed` is the only date left of it: the copy's messages
  /// carry the time of the copying.
  struct Original: Equatable {
    let session: String
    let changed: Date
  }

  /// What Codex copied, by the id of the copy (`external_agent_session_imports.json`).
  static func originals(_ data: Data) -> [String: Original] {
    let list = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    var originals: [String: Original] = [:]
    for record in list?["records"] as? [[String: Any]] ?? [] {
      guard let id = record["imported_thread_id"] as? String, let path = record["source_path"] as? String,
            let nanoseconds = (record["source_modified_at"] as? NSNumber)?.doubleValue else { continue }
      originals[id] = Original(session: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent,
                               changed: Date(timeIntervalSince1970: nanoseconds / 1e9))
    }
    return originals
  }

  struct CodexSession: Equatable {
    let id: String
    let folder: String
  }

  /// Whose session a Codex file is, from its first line; nil for a subagent's, or one in a temp folder.
  static func codexSession(line: String, temporary: String = NSTemporaryDirectory()) -> CodexSession? {
    guard let entry = object(line), entry["type"] as? String == "session_meta",
          let meta = entry["payload"] as? [String: Any], !(meta["source"] is [String: Any]),
          let id = meta["id"] as? String, let folder = meta["cwd"] as? String,
          !JournalTranscripts.isScratch(folder, temporary: temporary) else { return nil }
    return CodexSession(id: id, folder: folder)
  }

  /// A line of a Codex session: a message as Codex showed it, without what it adds for its model. In a copy, the
  /// messages with ids like "item-7" are the Claude session's: with `original` they are kept as that; without it (that
  /// session is already kept) they are left out.
  static func codex(line: String, session: CodexSession, isCopy: Bool, original: Original?, project: String?) -> MemoryItem? {
    guard let entry = object(line), let event = entry["payload"] as? [String: Any],
          event["type"] as? String == "item_completed", let item = event["item"] as? [String: Any],
          let role = ["UserMessage": MemoryItem.Role.user, "AgentMessage": .assistant][item["type"] as? String ?? ""],
          let id = item["id"] as? String, let text = written(item["content"]),
          let time = (entry["timestamp"] as? String).flatMap(JournalTime.parse) else { return nil }
    if isCopy, id.hasPrefix("item-") {
      return original.map { MemoryItem(source: .claude, externalID: "\(session.id):\(id)", role: role, agent: "Claude",
                                       project: project, session: $0.session, time: $0.changed, text: text) }
    }
    return MemoryItem(source: .codex, externalID: "\(session.id):\(id)", role: role, agent: "Codex", project: project,
                      session: session.id, time: time, text: text)
  }

  // MARK: Notes and Journal

  /// One of Claude's memory files.
  static func note(_ markdown: String, file: URL, changed: Date, project: String?) -> MemoryItem {
    let front = SlashCatalog.frontmatter(markdown)
    return MemoryItem(source: .note, externalID: file.path, agent: "Claude", project: project, time: changed,
                      title: SecretFilter.redact(front["description"] ?? front["name"]
                        ?? file.deletingPathExtension().lastPathComponent),
                      text: clean(HumanizeStyle.body(of: markdown)))
  }

  static func journal(_ entry: JournalEntry, calendar: Calendar, project: String?) -> MemoryItem {
    let parts = [("", entry.summary), ("Impact: ", entry.impact), ("Challenge: ", entry.challenge),
                 ("Approach: ", entry.approach), ("Outcome: ", entry.outcome), ("Lesson: ", entry.lesson),
                 ("Skills: ", entry.skills.joined(separator: ", "))]
    return MemoryItem(source: .journal, externalID: entry.id, agent: "Glance", project: project,
                      time: entry.day.start(in: calendar), title: SecretFilter.redact(entry.title),
                      text: clean(parts.filter { !$0.1.isEmpty }.map { $0.0 + $0.1 }.joined(separator: "\n")))
  }

  // MARK: Text

  private static func object(_ line: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
  }

  /// What the user or an agent wrote in a message: its text blocks, without the reminders tools hide in it. Nil when
  /// nothing is left, for a tool's output, and for a message a tool wrote.
  private static func written(_ content: Any?) -> String? {
    var text = content as? String ?? ""
    if let blocks = content as? [[String: Any]] {
      guard !blocks.contains(where: { $0["type"] as? String == "tool_result" }) else { return nil }
      // "Text" is Codex's.
      text = blocks.filter { ["text", "Text"].contains($0["type"] as? String) }.compactMap { $0["text"] as? String }
        .joined(separator: "\n\n")
    }
    text = text.replacingOccurrences(of: "(?s)<system-reminder>.*?</system-reminder>", with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty || injected.contains(where: text.hasPrefix) ? nil : clean(text)
  }

  private static func clean(_ text: String) -> String {
    let count = text.count
    return SecretFilter.redact(count > textLimit ? text.prefix(textLimit) + "\n[cut: \(count) characters in all]" : text)
  }
}
