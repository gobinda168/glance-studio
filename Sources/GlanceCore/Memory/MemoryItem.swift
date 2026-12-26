import Foundation

/// One thing Glance remembers for the user's agents (spec 2026-12-25-agent-memory-design.md): a message from a session,
/// one of Claude's memory files, a Journal entry, or a fact an agent saved.
public struct MemoryItem: Equatable, Sendable {
  public enum Source: String, CaseIterable, Sendable {
    case claude, codex, note, journal, saved
  }

  /// Who a session's message is from. `summary` is what Claude wrote to carry on when its context was full.
  public enum Role: String, Sendable {
    case user, assistant, summary
  }

  public var source: Source
  /// Its id where it came from: with `source`, what keeps it once however often it is read.
  public var externalID: String
  /// A session's message only.
  public var role: Role?
  /// Whose session, file or fact it is ("Claude", "Codex").
  public var agent: String
  /// The project's folder; nil when it has none.
  public var project: String?
  public var session: String?
  public var time: Date
  /// Empty for a message.
  public var title: String
  public var text: String

  public init(source: Source, externalID: String, role: Role? = nil, agent: String, project: String? = nil,
              session: String? = nil, time: Date, title: String = "", text: String) {
    self.source = source
    self.externalID = externalID
    self.role = role
    self.agent = agent
    self.project = project
    self.session = session
    self.time = time
    self.title = title
    self.text = text
  }
}
