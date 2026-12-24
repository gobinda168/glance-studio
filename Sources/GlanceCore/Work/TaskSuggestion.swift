import Foundation

/// Work Claude noticed on the way and proposed for later (spec 2026-12-24-calm-hyperviz-design.md §B).
public struct TaskSuggestion: Codable, Equatable, Identifiable, Sendable {
  /// The Claude app's `task_…`, or the message and line of a `suggest` block.
  public var id: String
  public var title: String, why: String
  /// What Claude wrote for the session that does it; "" for a line of a reply.
  public var prompt: String
  public var session: String
  /// The repository's main checkout: the worktree it was found in may be gone when it is started.
  public var project: String?
  public var at: Date

  public init(id: String, title: String, why: String, prompt: String, session: String, project: String?, at: Date) {
    self.id = id; self.title = title; self.why = why; self.prompt = prompt; self.session = session; self.project = project; self.at = at
  }

  /// The task it becomes: its title, then what Claude is to be told.
  public var task: String { [title, prompt.isEmpty ? why : prompt].filter { !$0.isEmpty }.joined(separator: "\n\n") }

  /// A `suggest` block's lines, "Title: why".
  public static func lines(_ block: String) -> [(title: String, why: String)] {
    block.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.map { line in
      guard let colon = line.range(of: ": ") else { return (line, "") }
      return (String(line[..<colon.lowerBound]), line[colon.upperBound...].trimmingCharacters(in: .whitespaces))
    }
  }
}

/// Finds them in a transcript, a line at a time.
public struct SuggestionScan: Sendable {
  public private(set) var found: [TaskSuggestion] = []
  public private(set) var withdrawn: Set<String> = []
  private var calls: [String: TaskSuggestion] = [:]
  private let session: String, project: String?

  public init(session: String, project: String? = nil) { self.session = session; self.project = project }

  /// A call has no result yet: reading on has to begin before it.
  public var isWaiting: Bool { !calls.isEmpty }

  /// What a line has to hold to be parsed at all; most don't, and some are megabytes.
  private static let marks = ["__start_session", "__dismiss_task", "```suggest"].map { Data($0.utf8) }
  private static let resultMark = Data("tool_use_id".utf8)

  public mutating func ingest(_ line: Data) {
    guard Self.marks.contains(where: { line.range(of: $0) != nil }) || isWaiting && line.range(of: Self.resultMark) != nil,
          let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], entry["isSidechain"] as? Bool != true,
          let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return }
    let at = (entry["timestamp"] as? String).flatMap(SessionTimeline.date) ?? .distantPast
    for part in content {
      switch part["type"] as? String {
      case "tool_use":
        guard let id = part["id"] as? String, let name = part["name"] as? String, let input = part["input"] as? [String: Any] else { continue }
        if name.hasSuffix("__start_session"), let title = input["title"] as? String {
          calls[id] = TaskSuggestion(id: "", title: title, why: input["background"] as? String ?? "", prompt: input["prompt"] as? String ?? "", session: session, project: project, at: at)
        } else if name.hasSuffix("__dismiss_task"), let task = input["task_id"] as? String {
          withdrawn.insert(task)
          found.removeAll { $0.id == task }
        }
      case "tool_result":
        guard let id = part["tool_use_id"] as? String, var one = calls.removeValue(forKey: id) else { continue }
        let text = part["content"] as? String ?? (part["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        guard text.hasPrefix("Proposed "), let task = text.firstMatch(of: #/\(task_id: (task_\w+)\)/#) else { continue }
        one.id = String(task.1)
        found.append(one)
      case "text":
        guard entry["type"] as? String == "assistant", let text = part["text"] as? String, let message = entry["uuid"] as? String else { continue }
        let lines = Blocks.split(text).filter { $0.kind == .code && $0.lang == "suggest" }.flatMap { TaskSuggestion.lines($0.markdown) }
        found += lines.enumerated().map { index, line in
          TaskSuggestion(id: "\(message)-\(index)", title: line.title, why: line.why, prompt: "", session: session, project: project, at: at)
        }
      default: continue
      }
    }
  }
}

/// What the Inbox keeps until it is started or dismissed.
public struct TaskSuggestionList: Codable, Equatable, Sendable {
  /// The newest first.
  public private(set) var items: [TaskSuggestion] = []
  /// Started or dismissed, so a transcript read again doesn't bring them back.
  private var gone: Set<String> = []

  public init() {}

  /// A fork or a resume copies its messages with their ids, and Claude may say the same thing twice.
  private static func work(_ one: TaskSuggestion) -> String { one.session + " " + one.title.lowercased() }

  public mutating func add(_ found: [TaskSuggestion]) {
    for one in found where !gone.contains(one.id) && !gone.contains(Self.work(one)) && !items.contains(where: { $0.id == one.id || Self.work($0) == Self.work(one) }) {
      items.append(one)
    }
    items.sort { ($0.at, $0.id) > ($1.at, $1.id) }
  }

  public mutating func remove(_ id: String) {
    gone.insert(id)
    if let one = items.first(where: { $0.id == id }) { gone.insert(Self.work(one)) }
    items.removeAll { $0.id == id }
  }

  /// Undo.
  public mutating func restore(_ one: TaskSuggestion) {
    gone.subtract([one.id, Self.work(one)])
    add([one])
  }

  /// What the Claude app says became of its cards. One it dropped after a week stays.
  public mutating func settle(_ resolved: [String: String]) {
    for (id, how) in resolved where how != "expired" && items.contains(where: { $0.id == id }) { remove(id) }
  }
}
