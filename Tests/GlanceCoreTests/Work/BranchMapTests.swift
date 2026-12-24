import Foundation
import Testing
@testable import GlanceCore

@Suite struct BranchMapTests {
  func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

  func tree(_ path: String, _ state: BranchStates.State = .unmerged, main: Bool = false, files: Int = 0, safe: Bool = false) -> WorktreeInfo {
    WorktreeInfo(path: path, branch: String(path.dropFirst(3)), isMain: main,
                 files: (0..<files).map { AttributedFile(path: "\($0)", status: "??", author: .outside) }, sessions: [], live: [],
                 merged: safe, tooMany: false, warning: false, added: 0, removed: 0, state: state)
  }
  func card(_ id: String, _ worktree: String, _ state: BoardState = .idle(since: nil), place: BoardCard.Place = .studio(surface: UUID()),
            activity: Double = 0) -> TaskCard {
    let session = BoardCard(id: id, title: "T" + id, project: "app", worktree: worktree, place: place, state: state, pill: .inProgress, activity: at(activity))
    return TaskCard(id: "session:" + id, todo: nil, title: "T" + id, project: "/r/app", projectName: "app", sessions: [session],
                    need: TaskBoard.need(session, facts: nil), left: nil, doneAt: nil)
  }
  func rows(_ trees: [WorktreeInfo], _ cards: [TaskCard] = [], app: String = "/Applications/Glance Studio.app") -> [BranchRow] {
    BranchMap.rows(trees: [RepoTree(repo: "/r/app/.git", name: "app", main: "/r/app", worktrees: trees)], cards: cards, facts: [:], app: app)
  }

  @Test func theFirstThatFitsNamesTheRow() {
    let all = rows([tree("/r/a", .merged, files: 2), tree("/r/b", .nothingNew), tree("/r/c", .merged, safe: true), tree("/r/d")])
    let states = Dictionary(uniqueKeysWithValues: all.map { ($0.path, $0.state) })
    #expect(states == ["/r/a": .uncommitted(2), "/r/b": .nothingNew, "/r/c": .merged, "/r/d": .unmerged])
    // A live session's own state comes before all of them; an ended one says nothing.
    #expect(rows([tree("/r/a", .merged, files: 2)], [card("1", "/r/a", .thinking)])[0].state == .session(.working, "Working"))
    #expect(rows([tree("/r/a", files: 2)], [card("1", "/r/a", .ended(at: nil))])[0].state == .uncommitted(2))
  }

  @Test func aRowIsNamedAfterItsSessionElseItsFolder() {
    let row = rows([tree("/r/a")], [card("1", "/r/a/", .ended(at: nil), activity: 5), card("2", "/r/a", activity: 1)])[0]
    #expect(row.title == "T2" && row.session == "2")
    #expect(rows([tree("/r/a")])[0].title == "a" && rows([tree("/r/a")])[0].session == nil)
  }

  @Test func severalSessionsOnMainAreCounted() {
    let two = [card("1", "/r/app"), card("2", "/r/app")]
    #expect(rows([tree("/r/app", main: true)], two)[0].title == "2 sessions on main" && rows([tree("/r/app", main: true)], [two[0]])[0].title == "T1")
    #expect(rows([tree("/r/a")], [card("1", "/r/a"), card("2", "/r/a", activity: 5)])[0].title == "T2")
  }

  @Test func whatNeedsTheUserComesFirstAndMainLast() {
    let all = rows([tree("/r/app", main: true), tree("/r/m", .merged, safe: true), tree("/r/o"), tree("/r/w"), tree("/r/q")],
                   [card("1", "/r/w", .thinking), card("2", "/r/q", .waiting(title: "?"))])
    #expect(all.map(\.path) == ["/r/q", "/r/w", "/r/o", "/r/m", "/r/app"])
  }

  @Test func whatIsInUseIsNotSafe() {
    let free = tree("/r/a", .merged, safe: true)
    #expect(rows([free])[0].safe && rows([free], [card("1", "/r/a", .ended(at: nil), place: .nowhere)])[0].safe)
    #expect(!rows([tree("/r/a", .merged)])[0].safe)
    #expect(!rows([free], [card("1", "/r/a")])[0].safe)
    // One in another terminal, or in the Claude app, running or resting: the ledger may not know it.
    #expect(!rows([free], [card("1", "/r/a", place: .external("Warp"))])[0].safe)
    #expect(!rows([free], [card("1", "/r/a", place: .claudeApp(id: "x", running: true))])[0].safe)
    #expect(!rows([free], [card("1", "/r/a", place: .claudeApp(id: "x", running: false))])[0].safe)
    // Studio itself, run from a build in there. A folder that only starts the same isn't it.
    #expect(!rows([free], app: "/r/a/build/Glance Studio.app")[0].safe && rows([free], app: "/r/ab/Glance Studio.app")[0].safe)
  }

  @Test func aSessionInAFolderBelowCounts() {
    var one = card("1", "/r/b")
    #expect(!BranchMap.isInUse("/tmp/a", sessions: one.sessions, app: ""))
    // macOS's own two names for one folder.
    one.sessions[0].cwd = "/private/tmp/a/web"
    #expect(BranchMap.isInUse("/tmp/a", sessions: one.sessions, app: "") && !BranchMap.isInUse("/tmp/a/w", sessions: one.sessions, app: ""))
  }

  func server(_ port: Int, _ folder: String, session: String? = nil, app: String? = nil) -> LocalServer {
    LocalServer(pid: 1, started: 1, port: port, folder: folder, name: "vite", session: session, app: app)
  }
  func served(_ trees: [WorktreeInfo], _ cards: [TaskCard] = [], _ servers: [LocalServer], agents: [String: [RunningAgent]] = [:]) -> [BranchRow] {
    BranchMap.rows(trees: [RepoTree(repo: "/r/app/.git", name: "app", main: "/r/app", worktrees: trees)], cards: cards, facts: [:], app: "", servers: servers,
                   listening: servers.map(\.folder), agents: agents)
  }

  @Test func aRowHasTheServersOfItsFolderElseOfItsSession() {
    let two = [tree("/r/a"), tree("/r/b")], one = [card("1", "/r/a")]
    func ports(_ server: LocalServer) -> [String: [Int]] { Dictionary(uniqueKeysWithValues: served(two, one, [server]).map { ($0.path, $0.servers.map(\.port)) }) }
    #expect(ports(server(1, "/r/b/web", session: "1")) == ["/r/a": [], "/r/b": [1]])
    #expect(ports(server(1, "/tmp/x", session: "1")) == ["/r/a": [1], "/r/b": []])
    #expect(ports(server(1, "/tmp/x", session: "gone")) == ["/r/a": [], "/r/b": []])
    // One nobody's session started isn't shown, and still counts below.
    #expect(ports(server(1, "/r/b")) == ["/r/a": [], "/r/b": []])
  }

  @Test func aClaudeAppSessionIsKnownByTheAppsOwnId() {
    let app = card("1", "/r/a", place: .claudeApp(id: "local_1", running: true))
    #expect(served([tree("/r/a")], [app], [server(1, "/tmp/x", session: "other", app: "local_1")])[0].servers.map(\.port) == [1])
  }

  @Test func aServerKeepsItsFolder() {
    let free = [tree("/r/a", .merged, safe: true)]
    #expect(served(free, [], [])[0].safe)
    for one in [server(1, "/r/a/web", session: "gone"), server(1, "/r/a")] {
      let row = served(free, [], [one])[0]
      #expect(!row.safe && row.state == .served)
    }
    #expect(served(free, [], [server(1, "/r/ab", session: "x")])[0].safe)
  }

  @Test func aRowCountsTheAgentsOfItsOpenSessions() {
    let agents = ["1": [RunningAgent(id: "a", title: "Check", started: at(0))], "2": [RunningAgent(id: "b", title: "Old", started: at(0))]]
    let row = served([tree("/r/a")], [card("1", "/r/a"), card("2", "/r/a", .ended(at: nil))], [], agents: agents)[0]
    #expect(row.agents.map(\.id) == ["a"])
  }

  @Test func keysMoveThroughTheRows() {
    let all = rows([tree("/r/a"), tree("/r/b")]), ids = all.map(\.path)
    #expect(BranchMap.step(.next, from: nil, in: all) == ids[0] && BranchMap.step(.next, from: ids[0], in: all) == ids[1])
    #expect(BranchMap.step(.next, from: ids[1], in: all) == ids[1] && BranchMap.step(.previous, from: ids[1], in: all) == ids[0])
    #expect(BranchMap.step(.lane(2), from: ids[0], in: all) == nil && BranchMap.step(.next, from: nil, in: []) == nil)
  }
}
