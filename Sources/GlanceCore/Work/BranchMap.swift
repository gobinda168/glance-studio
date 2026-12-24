import Foundation

/// One worktree on Command's Map (spec 2026-12-24-command-peek-design.md §2).
public struct BranchRow: Equatable, Identifiable, Sendable {
  public enum State: Equatable, Sendable {
    /// Its live session's lane, and why it is there.
    case session(TaskLane, String)
    case uncommitted(Int)
    /// Merged, and kept by a server that runs in it.
    case served
    case nothingNew, merged, unmerged
  }

  public var path: String
  public var branch: String?
  public var title: String
  public var project: String
  /// The common git folder, and the main checkout.
  public var repo: String, main: String
  public var isMain: Bool
  public var state: State
  /// How its line is drawn: back into main, or not.
  public var line: BranchStates.State
  /// What a click shows: its most urgent live session, else its newest.
  public var session: String?
  public var changed: Int
  /// Claude's servers that run in it, or that its sessions left elsewhere; and its open sessions' agents.
  public var servers: [LocalServer] = []
  public var agents: [RunningAgent] = []
  /// Merged, clean and nobody in it. Read again before anything is deleted (`WorktreeBook.removeMerged`).
  public var safe: Bool
  public var active: Date?
  public var id: String { path }
}

public enum BranchMap {
  /// Every worktree git lists, project by project; in each what needs the user first, then what works, then the rest.
  /// `cards`: all of them, whatever the board is filtered to. `app`: Studio's own bundle.
  /// `listening`: the folders anything listens in, more than `servers` shows.
  public static func rows(trees: [RepoTree], cards: [TaskCard], facts: [String: SessionFacts], app: String,
                          servers: [LocalServer] = [], listening: [String] = [], agents: [String: [RunningAgent]] = [:]) -> [BranchRow] {
    let sessions = cards.flatMap(\.sessions)
    let titles = Dictionary(cards.flatMap { card in card.sessions.map { ($0.id, card.sessions.count > 1 ? $0.title : card.title) } }, uniquingKeysWith: { a, _ in a })
    let byTree = Dictionary(grouping: sessions.filter { $0.worktree != nil }) { BoardWorktrees.key($0.worktree ?? "") }
    let paths = trees.flatMap(\.worktrees).map(\.path)
    let serversByTree = Dictionary(grouping: servers.filter(\.isClaudes)) { server in
      (LocalServers.worktree(of: server.folder, in: paths) ?? sessions.first { $0.started(server) }?.worktree).map(BoardWorktrees.key) ?? ""
    }
    var ranked: [(rank: Int, row: BranchRow)] = []
    for tree in trees {
      for info in tree.worktrees {
        let mine = (byTree[BoardWorktrees.key(info.path)] ?? []).map { (card: $0, need: TaskBoard.need($0, facts: facts[$0.id])) }
          .sorted { ($0.card.isEnded ? 1 : 0, $0.need.lane.order, $0.need.rank, $1.card.activity) < ($1.card.isEnded ? 1 : 0, $1.need.lane.order, $1.need.rank, $0.card.activity) }
        let live = mine.first.flatMap { $0.card.isEnded ? nil : $0.need }
        let isServed = LocalServers.runs(in: info.path, listening)
        let state: BranchRow.State = if let live { .session(live.lane, live.lane == .working ? "Working" : live.why) }
          else if !info.files.isEmpty { .uncommitted(info.files.count) }
          else if info.merged, isServed { .served }
          else { switch info.state { case .merged: .merged; case .nothingNew: .nothingNew; case .unmerged: .unmerged } }
        let safe = info.merged && !isServed && !isInUse(info.path, sessions: sessions, app: app)
        let rank = live.map(\.lane.order) ?? (info.isMain ? 9 : safe ? 8 : info.state == .merged ? 7 : 6)
        ranked.append((rank, BranchRow(path: info.path, branch: info.branch, title: title(info, mine.map(\.card), titles),
                                       project: tree.name, repo: tree.repo, main: tree.main, isMain: info.isMain, state: state, line: info.state,
                                       session: mine.first?.card.id, changed: info.files.count,
                                       servers: serversByTree[BoardWorktrees.key(info.path)] ?? [],
                                       agents: mine.filter { !$0.card.isEnded }.flatMap { agents[$0.card.id] ?? [] }, safe: safe,
                                       active: (mine.map(\.card.activity) + info.sessions.map { $0.ended ?? $0.started }).max())))
      }
    }
    return ranked.sorted {
      if $0.row.repo != $1.row.repo { return ($0.row.project.lowercased(), $0.row.repo) < ($1.row.project.lowercased(), $1.row.repo) }
      if $0.rank != $1.rank { return $0.rank < $1.rank }
      return ($0.row.active ?? .distantPast, $1.row.path) > ($1.row.active ?? .distantPast, $0.row.path)
    }.map(\.row)
  }

  private static func title(_ info: WorktreeInfo, _ sessions: [BoardCard], _ titles: [String: String]) -> String {
    let live = sessions.filter { !$0.isEnded }.count
    return info.isMain && live > 1 ? "\(live) sessions on main" : sessions.first.flatMap { titles[$0.id] } ?? info.name
  }

  /// A session that isn't over is in it or below it, in Studio, another terminal or the Claude app; or Studio itself is.
  public static func isInUse(_ path: String, sessions: [BoardCard], app: String) -> Bool {
    let folder = BoardWorktrees.key(path)
    func holds(_ other: String?) -> Bool {
      guard let other = other.map(BoardWorktrees.key) else { return false }
      return other == folder || other.hasPrefix(folder + "/")
    }
    return holds(app) || sessions.contains { !$0.isEnded && (holds($0.worktree) || holds($0.cwd)) }
  }

  /// j and k. The lanes' keys do nothing here.
  public static func step(_ action: BoardKeys.Action, from path: String?, in rows: [BranchRow]) -> String? {
    guard !rows.isEmpty, action == .next || action == .previous else { return nil }
    guard let at = rows.firstIndex(where: { $0.path == path }) else { return rows[0].path }
    return rows[min(max(at + (action == .next ? 1 : -1), 0), rows.count - 1)].path
  }
}

extension BoardCard {
  /// The server inherited this session's id, or the Claude app's for it.
  public func started(_ server: LocalServer) -> Bool {
    if server.session == id { return true }
    if case .claudeApp(let app, _) = place { return server.app == app }
    return false
  }
}

private extension TaskLane {
  /// What needs the user, what works, what is ready, the rest.
  var order: Int { switch self { case .needsYou: 0; case .working: 1; case .ready: 2; case .inbox: 3; case .done: 4 } }
}
