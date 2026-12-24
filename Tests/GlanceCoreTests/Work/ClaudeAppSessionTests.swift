import Foundation
import Testing
@testable import GlanceCore

@Suite struct ClaudeAppSessionTests {
  let cli = "11111111-2222-3333-4444-555555555555"
  let now = Date(timeIntervalSince1970: 2_000_000)
  func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }

  func file(_ change: [String: Any?] = [:]) -> Data {
    var all: [String: Any] = [
      "sessionId": "local_ab-12", "cliSessionId": cli, "title": "Search is slow", "cwd": "/w/acme/.wt/x", "originCwd": "/w/acme",
      "lastActivityAt": 1_999_000_000, "isArchived": false, "lastAssistantUuid": "u9", "postTurnSummaryFor": "u9",
      "latestUserFrameAt": 1_998_000_000, "lastTurnEdgeAt": 1_999_000_000, "remoteMcpServersConfig": [["token": "secret"]],
      "postTurnSummary": ["status_category": "blocked", "status_detail": "Two ways\nto fix it", "needs_action": "Pick one"],
    ]
    for (key, value) in change { all[key] = value }
    return try! JSONSerialization.data(withJSONObject: all)
  }
  func entry(_ id: String, _ place: BoardCard.Place, live: Bool) -> BoardEntry {
    BoardEntry(id: id, task: "old", project: "acme", repo: "/r", main: "/r", branch: "feat/x", worktree: "/w", cwd: nil, transcript: nil,
               place: place, live: live, ended: live ? nil : at(5), started: at(1), mixed: false)
  }

  @Test func readsAFile() throws {
    let s = try #require(ClaudeAppSession(file: file()))
    #expect(s.id == "local_ab-12" && s.session == cli && s.title == "Search is slow" && s.project == "acme")
    #expect(s.standing == .blocked && s.detail == "Two ways to fix it" && s.needs == "Pick one" && s.lastActivity == at(1_999_000))
    #expect(!String(describing: s).contains("secret"))
  }

  @Test func saysWhatBecameOfItsSuggestedTasks() {
    #expect(ClaudeAppSession(file: file(["resolvedBackgroundTaskSuggestions": ["task_a": "expired"]]))?.suggested == ["task_a": "expired"])
    #expect(ClaudeAppSession(file: file(["resolvedBackgroundTaskSuggestions": ["task_a": 1]]))?.suggested == [:])
  }

  @Test func anOldStatusIsNotTheCurrentOne() {
    // A reply since the summary, and a message since the last turn ended.
    #expect(ClaudeAppSession(file: file(["lastAssistantUuid": "u10"]))?.standing == nil)
    #expect(ClaudeAppSession(file: file(["latestUserFrameAt": 1_999_500_000]))?.standing == nil)
    #expect(ClaudeAppSession(file: file(["postTurnSummary": ["status_category": "something_new"]]))?.standing == nil)
  }

  @Test func aChangedFormatCostsOnlyWhatChanged() {
    let s = ClaudeAppSession(file: file(["title": 7, "postTurnSummary": "text", "isArchived": nil]))
    #expect(s?.title == nil && s?.standing == nil && s?.archived == false && s?.session == cli)
    #expect(ClaudeAppSession(file: file(["cliSessionId": nil])) == nil && ClaudeAppSession(file: Data("{".utf8)) == nil)
    #expect(ClaudeAppSession(file: file(["sessionId": "local_a&prompt=rm"])) == nil && ClaudeAppSession.link("local_a b") == nil)
    #expect(ClaudeAppSession.link("local_ab-12")?.absoluteString == "claude://code/continue?session=local_ab-12")
  }

  @Test func oneCardEachWithTheLedgersBranch() throws {
    let s = try #require(ClaudeAppSession(file: file()))
    let ended = BoardEntries.adding([s], to: [entry(cli, .nowhere, live: false)], attached: [], now: now)
    #expect(ended.count == 1 && ended[0].live && ended[0].ended == nil && ended[0].branch == "feat/x" && ended[0].task == "Search is slow")
    #expect(ended[0].place == .claudeApp(id: "local_ab-12", running: false))
    let busy = BoardEntries.adding([s], to: [entry(cli, .external(WorktreeWarnings.place(nil)), live: true)], attached: [], now: now)
    #expect(busy[0].place == .claudeApp(id: "local_ab-12", running: true))
    #expect(BoardEntries.adding([s], to: [], attached: [], now: now).map(\.project) == ["acme"])
    // Resumed in Studio or in Warp, it is theirs.
    for place in [BoardCard.Place.studio(surface: UUID()), .external("Warp")] {
      #expect(BoardEntries.adding([s], to: [entry(cli, place, live: true)], attached: [], now: now) == [entry(cli, place, live: true)])
    }
  }

  @Test func whatTheLedgerLacksComesFromTheApp() throws {
    let s = try #require(ClaudeAppSession(file: file()))
    #expect(BoardEntries.adding([s], to: [entry(cli, .nowhere, live: false)], attached: [], now: now)[0].cwd == "/w/acme/.wt/x")
    // Old, and known to the ledger: over, as any other ended session, and not kept past those.
    let later = BoardEntries.adding([s], to: [entry(cli, .nowhere, live: false)], attached: [], now: now.addingTimeInterval(20 * 86400))
    #expect(!later[0].live && !s.isShown(now.addingTimeInterval(20 * 86400)) && s.isShown(now))
  }

  @Test func oldAndArchivedOnesOnlyOnATask() throws {
    var s = try #require(ClaudeAppSession(file: file()))
    let later = now.addingTimeInterval(20 * 86400)
    #expect(BoardEntries.adding([s], to: [], attached: [], now: later).isEmpty)
    #expect(BoardEntries.adding([s], to: [], attached: [cli], now: later).map(\.live) == [true])
    s.archived = true
    #expect(BoardEntries.adding([s], to: [], attached: [], now: now).isEmpty)
    #expect(BoardEntries.adding([s], to: [], attached: [cli], now: now).map(\.live) == [false])
  }

  func card(_ state: BoardState = .idle(since: nil), merged: Bool = false) -> BoardCard {
    BoardCard(id: cli, title: "T", project: "acme", transcript: "/t", place: .claudeApp(id: "local_a", running: false), state: state,
              pill: .inProgress, pr: merged ? BoardPR(number: 1, merged: true, checks: .passing) : nil, activity: at(1))
  }
  func facts(_ standing: ClaudeAppSession.Standing?) -> SessionFacts {
    var facts = SessionFacts(userAsked: "Fix it")
    facts.add(ClaudeAppSession(id: "local_a", session: cli, lastActivity: at(1), userAt: at(10), turnEnded: at(20), standing: standing,
                               detail: "Found it", needs: "Pick one"))
    return facts
  }

  @Test func theLanesOfTheSpecsTable() {
    func need(_ s: ClaudeAppSession.Standing?, _ card: BoardCard) -> TaskNeed { TaskBoard.need(card, facts: facts(s)) }
    #expect(need(.blocked, card()).why == "Waiting on you" && need(.blocked, card(merged: true)).lane == .needsYou)
    #expect(need(.blocked, card(.thinking)).lane == .working && need(.blocked, card(.ended(at: nil))).why == "Session ended")
    #expect(need(.reviewReady, card()).why == "Ready to review" && need(.completed, card(merged: true)).why == "Merged")
    #expect(need(.completed, card()).lane == .ready && need(nil, card()).why == "Claude replied")
  }

  @Test func finishedOnesFoldAndWaitingOnesSayWhatFor() {
    func build(_ s: ClaudeAppSession.Standing, todo: Captures.Todo? = nil, doneAt: Date? = nil) -> TaskCard {
      TaskBoard.cards(todos: todo.map { [$0] } ?? [], info: todo.map { [$0.id.uuidString: TaskInfo(sessions: [TaskSession(id: cli)], doneAt: doneAt)] } ?? [:],
                      sessions: [card()], facts: [cli: facts(s)])[0]
    }
    let finished = build(.completed)
    #expect(finished.isFinished && finished.left == TaskLeft(label: "Claude", text: "Found it") && TaskBoard.projects([finished]).isEmpty)
    #expect(TaskKeys.order([finished], doneOpen: true).isEmpty && TaskKeys.order([finished], doneOpen: false, finishedOpen: true).count == 1)
    #expect(!build(.completed, todo: Captures.Todo(text: "a")).isFinished)
    #expect(build(.blocked).left == TaskLeft(label: "Needs", text: "Pick one"))
    // Done is over until it stops for the user again.
    let done = Captures.Todo(text: "a", status: .done)
    #expect(build(.blocked, todo: done, doneAt: at(15)).lane == .needsYou && build(.blocked, todo: done, doneAt: at(25)).lane == .done)
  }

  @Test func onlyWhatTheAppDoesNotSayNeedsTheTranscript() {
    var s = ClaudeAppSession(id: "local_a", session: cli, lastActivity: at(0), standing: .completed)
    #expect(!s.needsTranscript(running: false, now: at(700)) && s.needsTranscript(running: false, now: at(500)))
    #expect(s.needsTranscript(running: true, now: at(700)))
    s.standing = nil
    #expect(s.needsTranscript(running: false, now: at(700)))
  }
}
