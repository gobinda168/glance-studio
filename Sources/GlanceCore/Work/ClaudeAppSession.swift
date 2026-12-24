import Foundation

/// A Claude Code session of the Claude app on this Mac, from the file the app keeps for it (spec §2). The format is the
/// app's own and undocumented: every field may be missing, and only these are read. The files also hold connector
/// settings, which are never decoded.
public struct ClaudeAppSession: Equatable, Sendable {
  /// Where the app's own summary says the last turn left things.
  public enum Standing: String, Equatable, Sendable { case blocked, reviewReady = "review_ready", completed }

  /// The app's id (`local_…`), which opens it there.
  public var id: String
  /// Claude's session id: the transcript's, the ledger's and the board card's.
  public var session: String
  /// Ids it had before, as `/clear` gives a new one.
  public var earlier: [String]
  public var title: String?
  /// The folder it was started for, and where it runs (its worktree, when it has one).
  public var folder: String?
  public var cwd: String?
  public var branch: String?
  public var lastActivity: Date
  public var archived: Bool
  public var userAt: Date?
  public var turnEnded: Date?
  /// Nil once something has happened since the summary was written, so an old status is never shown as the current one.
  public var standing: Standing?
  public var detail: String?
  /// What it waits for.
  public var needs: String?
  /// What became of the tasks Claude suggested there, by id: `started_notified`, `expired`.
  public var suggested: [String: String] = [:]

  public init(id: String, session: String, earlier: [String] = [], title: String? = nil, folder: String? = nil, cwd: String? = nil,
              branch: String? = nil, lastActivity: Date, archived: Bool = false, userAt: Date? = nil, turnEnded: Date? = nil,
              standing: Standing? = nil, detail: String? = nil, needs: String? = nil) {
    self.id = id; self.session = session; self.earlier = earlier; self.title = title; self.folder = folder; self.cwd = cwd
    self.branch = branch; self.lastActivity = lastActivity; self.archived = archived; self.userAt = userAt
    self.turnEnded = turnEnded; self.standing = standing; self.detail = detail; self.needs = needs
  }

  /// Nil for a file that isn't a session, or one with nothing said in it yet.
  public init?(file data: Data) {
    guard let file = try? JSONDecoder().decode(File.self, from: data), let id = file.sessionId, Self.isAppID(id),
          let session = file.cliSessionId, WorkStore.isSessionID(session), let last = file.lastActivityAt else { return nil }
    func date(_ milliseconds: Double?) -> Date? { milliseconds.map { Date(timeIntervalSince1970: $0 / 1000) } }
    func text(_ value: String?) -> String? {
      let line = value?.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
      return line.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) }
    }
    self.init(id: id, session: session, earlier: (file.priorCliSessionIds ?? []).filter(WorkStore.isSessionID), title: text(file.title),
              folder: file.originCwd ?? file.cwd, cwd: file.cwd, branch: file.branch,
              lastActivity: Date(timeIntervalSince1970: last / 1000), archived: file.isArchived ?? false,
              userAt: date(file.latestUserFrameAt), turnEnded: date(file.lastTurnEdgeAt))
    suggested = file.resolvedBackgroundTaskSuggestions ?? [:]
    if let summary = file.postTurnSummary, let of = file.postTurnSummaryFor, of == file.lastAssistantUuid,
       (file.latestUserFrameAt ?? 0) <= (file.lastTurnEdgeAt ?? 0) {
      standing = summary.status_category.flatMap(Standing.init)
      detail = text(summary.status_detail)
      needs = text(summary.needs_action)
    }
  }

  /// It goes into a link, so nothing but the app's own form.
  static func isAppID(_ id: String) -> Bool { id.range(of: #"\Alocal_[0-9A-Za-z-]{1,80}\z"#, options: .regularExpression) != nil }

  /// Opens the session in the Claude app. (`claude://resume` would import a copy instead.)
  public static func link(_ id: String) -> URL? { isAppID(id) ? URL(string: "claude://code/continue?session=\(id)") : nil }

  public static let shownFor: TimeInterval = 14 * 86400
  /// A turn begun and not written to for this long isn't taken as still running, unless its process is.
  public static let quietAfter: TimeInterval = 600

  /// On the board by itself; any other only when a task has it.
  public func isShown(_ now: Date) -> Bool { !archived && now.timeIntervalSince(lastActivity) < Self.shownFor }

  /// Whether its transcript has to be followed: the app's status covers a session at rest.
  public func needsTranscript(running: Bool, now: Date) -> Bool {
    standing == nil || running || now.timeIntervalSince(lastActivity) < Self.quietAfter
  }

  /// The project a card shows. A session with no folder of the user's runs in one of the app's own.
  var project: String {
    guard let folder, !folder.contains("/Library/Application Support/") else { return "Claude app" }
    return URL(fileURLWithPath: folder).lastPathComponent
  }

  private struct File: Decodable {
    struct Summary: Decodable { var status_category, status_detail, needs_action: String? }
    var sessionId, cliSessionId, title, cwd, originCwd, branch, lastAssistantUuid, postTurnSummaryFor: String?
    var priorCliSessionIds: [String]?
    var lastActivityAt, latestUserFrameAt, lastTurnEdgeAt: Double?
    var isArchived: Bool?
    var postTurnSummary: Summary?
    var resolvedBackgroundTaskSuggestions: [String: String]?

    enum CodingKeys: CodingKey {
      case sessionId, cliSessionId, title, cwd, originCwd, branch, lastAssistantUuid, postTurnSummaryFor, priorCliSessionIds,
           lastActivityAt, latestUserFrameAt, lastTurnEdgeAt, isArchived, postTurnSummary,
           resolvedBackgroundTaskSuggestions
    }

    /// Field by field: one that changed its type is as good as missing.
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      func read<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decode(T.self, forKey: key) }
      sessionId = read(.sessionId); cliSessionId = read(.cliSessionId); title = read(.title); cwd = read(.cwd)
      originCwd = read(.originCwd); branch = read(.branch); lastAssistantUuid = read(.lastAssistantUuid)
      postTurnSummaryFor = read(.postTurnSummaryFor); priorCliSessionIds = read(.priorCliSessionIds)
      lastActivityAt = read(.lastActivityAt); latestUserFrameAt = read(.latestUserFrameAt); lastTurnEdgeAt = read(.lastTurnEdgeAt)
      isArchived = read(.isArchived); postTurnSummary = read(.postTurnSummary)
      resolvedBackgroundTaskSuggestions = read(.resolvedBackgroundTaskSuggestions)
    }
  }
}

extension BoardEntries {
  /// The Claude app's sessions among the others, one card each. The ledger, when it knows one, gives the branch and the
  /// worktree; the app gives its title and whether it's over, as it stops `claude` between turns and by the ledger alone
  /// they'd all look ended. One open in Studio stays Studio's, and one running in a named terminal that terminal's.
  public static func adding(_ app: [ClaudeAppSession], to entries: [BoardEntry], attached: Set<String>, now: Date) -> [BoardEntry] {
    var entries = entries
    let at = Dictionary(entries.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    for session in Dictionary(app.map { ($0.session, $0) }, uniquingKeysWith: { $0.lastActivity > $1.lastActivity ? $0 : $1 }).values
      .sorted(by: { $0.session < $1.session }) {
      let open = !session.archived && (session.isShown(now) || attached.contains(session.session))
      if let index = at[session.session] {
        switch entries[index].place {
        case .studio: continue
        case .external(let name) where name != WorktreeWarnings.place(nil): continue
        default: break
        }
        entries[index].place = .claudeApp(id: session.id, running: entries[index].live)
        entries[index].live = open
        entries[index].ended = open ? nil : session.lastActivity
        entries[index].task = session.title ?? entries[index].task
        entries[index].cwd = entries[index].cwd ?? session.cwd
      } else if open || attached.contains(session.session) {
        entries.append(BoardEntry(id: session.session, task: session.title, project: session.project, repo: nil, main: session.folder,
                                  branch: session.branch, worktree: nil, cwd: session.cwd, transcript: nil,
                                  place: .claudeApp(id: session.id, running: false), live: open, ended: open ? nil : session.lastActivity,
                                  started: session.lastActivity, mixed: false))
      }
    }
    return entries
  }
}
