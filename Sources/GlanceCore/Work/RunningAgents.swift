import Foundation

/// An agent a session has at work now.
public struct RunningAgent: Equatable, Sendable, Identifiable {
  public var id: String
  /// What Claude asked it to do, in a few words.
  public var title: String
  public var started: Date
}

/// Reads them from the files Claude Code keeps beside a session's transcript. `finished` comes into an agent's file when it
/// ends; a stopped one never gets it, but its transcript ends with the interruption; one that died with its `claude` has
/// neither, and began before the session's present process. Blocking: never on the main thread.
public enum RunningAgents {
  /// One silent for longer isn't counted: a tool call lasts ten minutes at most.
  static let quietLimit: TimeInterval = 3600
  private static let interrupted = Data("Request interrupted by user".utf8)

  private struct Meta: Decodable {
    var description: String?
    var agentType: String?
    var finished: Bool?
  }

  /// `claude`: the process that runs the session.
  public static func read(transcript: String, claude pid: Int32) -> [RunningAgent] {
    read(transcript: transcript, claudeStarted: LocalServers.started(pid).map { Date(timeIntervalSince1970: Double($0) / 1_000_000) }, now: Date())
  }

  /// `claudeStarted`: when the process that runs the session began. Without it nothing can be told, so there are none.
  static func read(transcript: String, claudeStarted: Date?, now: Date) -> [RunningAgent] {
    guard let claudeStarted, transcript.hasSuffix(".jsonl") else { return [] }
    let folder = URL(fileURLWithPath: String(transcript.dropLast(".jsonl".count))).appendingPathComponent("subagents")
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    return files.compactMap { file -> RunningAgent? in
      // Written as the agent starts, and again only as it finishes.
      guard file.lastPathComponent.hasPrefix("agent-"), file.lastPathComponent.hasSuffix(".meta.json"),
            let started = modified(file), started >= claudeStarted,
            let data = try? Data(contentsOf: file), let meta = try? JSONDecoder().decode(Meta.self, from: data), meta.finished != true else { return nil }
      let id = String(file.lastPathComponent.dropLast(".meta.json".count))
      let transcript = folder.appendingPathComponent(id + ".jsonl")
      guard now.timeIntervalSince(modified(transcript) ?? started) < quietLimit, !endsInterrupted(transcript) else { return nil }
      return RunningAgent(id: id, title: meta.description ?? meta.agentType ?? "Agent", started: started)
    }
    .sorted { ($0.started, $0.id) < ($1.started, $1.id) }
  }

  private static func modified(_ file: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
  }

  private static func endsInterrupted(_ transcript: URL) -> Bool {
    guard let file = try? FileHandle(forReadingFrom: transcript) else { return false }
    defer { try? file.close() }
    let size = (try? file.seekToEnd()) ?? 0
    try? file.seek(toOffset: size > 8192 ? size - 8192 : 0)
    guard let tail = try? file.readToEnd(), let last = tail.split(separator: UInt8(ascii: "\n")).last else { return false }
    return last.range(of: interrupted) != nil
  }
}
