import Foundation
import Testing
@testable import GlanceCore

@Suite struct TaskBoardTests {
  typealias Todo = Captures.Todo
  func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
  let tool = RunningTool(id: "t", name: "Bash", detail: "npm test", since: nil)
  let crit = ProofGap(level: .crit, text: "PR checks failing")
  let said = SessionFacts(claudeSaid: "Fixed. Open a PR?", userAsked: "Fix it")

  func session(_ id: String = "s", _ state: BoardState = .idle(since: Date(timeIntervalSince1970: 1)), pill: ProofPill = .inProgress,
               gaps: [ProofGap] = [], merged: Bool = false, project: String = "acme", activity: Double = 0) -> BoardCard {
    BoardCard(id: id, title: "T-" + id, project: project, branch: "feat/" + id, transcript: "/t/\(id).jsonl",
              place: .studio(surface: UUID()), state: state, pill: pill, gaps: gaps,
              pr: merged ? BoardPR(number: 1, merged: true, checks: .passing) : nil, activity: at(activity))
  }
  func build(_ todos: [Todo], _ links: [UUID: [String]] = [:], _ sessions: [BoardCard], facts: [String: SessionFacts]? = nil,
             doneAt: Date? = nil) -> [TaskCard] {
    let info = Dictionary(uniqueKeysWithValues: links.map { key, ids in
      (key.uuidString, TaskInfo(sessions: ids.map { TaskSession(id: $0) }, doneAt: doneAt)) })
    return TaskBoard.cards(todos: todos, info: info, sessions: sessions,
                           facts: facts ?? Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, said) }))
  }
  func need(_ card: BoardCard, _ facts: SessionFacts? = SessionFacts(claudeSaid: "x")) -> TaskNeed { TaskBoard.need(card, facts: facts) }

  // MARK: Tickets

  func ticket(_ key: String, _ title: String, url: String? = nil) -> Ticket {
    Ticket(tracker: "jira", key: key, title: title, status: "To Do", statusCategory: .todo, url: url.flatMap(URL.init(string:)),
           transitions: [], group: .assigned)
  }

  @Test func aTicketsTaskSaysWhatToDoAndItsBranchKeepsTheKey() {
    let one = ticket("ENG-12", "Sign-in fails when the session cookie has expired twice", url: "https://acme.test/ENG-12")
    let words = TaskBoard.words(for: one)
    #expect(words.title == "ENG-12: " + one.title && words.notes.hasPrefix("Work on this ticket: https://acme.test/ENG-12\n"))
    #expect(TaskBoard.words(for: ticket("ENG-1", "x")).notes.hasPrefix("Work on this ticket\n"))
    let branch = WorktreeActions.slug(words.title)
    #expect(TicketKeys.mentioned(in: branch, tickets: [one, ticket("ENG-1", "x")], repository: nil).map(\.key) == ["ENG-12"])
  }

  @Test func aTicketHasOneOpenTask() {
    let done = Todo(text: "a", status: .done), open = Todo(text: "b", status: .doing), other = Todo(text: "c")
    let info = [done, open].reduce(into: [String: TaskInfo]()) { $0[$1.id.uuidString] = TaskInfo(ticket: "jira:ENG-12") }
    #expect(TaskBoard.openTask(forTicket: "jira:ENG-12", todos: [done, other, open], info: info) == open.id)
    #expect(TaskBoard.openTask(forTicket: "jira:ENG-12", todos: [done, other], info: info) == nil)
    #expect(TaskBoard.openTask(forTicket: "jira:ENG-1", todos: [open], info: info) == nil)
  }

  // MARK: The spec's table, row by row

  @Test func aPromptNeedsYouAndSaysWhichKind() {
    #expect(need(session("s", .waiting(title: "Run?")), SessionFacts(asking: .permission)).why == "Needs permission")
    #expect(need(session("s", .waiting(title: "?")), SessionFacts(asking: .question)).why == "Has a question")
    #expect(need(session("s", .waiting(title: "?")), SessionFacts(asking: .plan)).why == "Plan to approve")
    #expect(need(session("s", .waiting(title: "?"), merged: true)).lane == .needsYou)
  }

  @Test func workingBeatsAFailedCheck() {
    let busy = need(session("s", .tool(tool), pill: .needsWork, gaps: [crit]))
    #expect(busy.lane == .working && busy.why == "npm test")
    #expect(need(session("s", .thinking, pill: .needsWork)).why == "Thinking")
  }

  @Test func restingSessions() {
    #expect(need(session(merged: true)) == TaskNeed(lane: .done, rank: 9, why: "Merged"))
    #expect(need(session("s", .ended(at: nil))).why == "Session ended")
    #expect(need(session(gaps: [crit])) == TaskNeed(lane: .needsYou, rank: 1, why: "PR checks failing"))
    #expect(need(session(pill: .needsWork)).why == "Checks failed")
    #expect(need(session(pill: .ready)).lane == .ready)
    #expect(need(session()) == TaskNeed(lane: .needsYou, rank: 3, why: "Claude replied"))
  }

  /// Opening the board: a live session whose transcript hasn't been read must not look like it's the user's turn.
  @Test func anUnreadSessionIsNotTheUsersTurn() {
    #expect(need(session(), nil) == TaskNeed(lane: .working, rank: 8, why: "Checking"))
    #expect(need(session("s", .idle(since: nil)), SessionFacts()).why == "Ready for a first message")
  }

  // MARK: Tasks

  @Test func aTaskWithoutASession() {
    let cards = build([Todo(text: "a"), Todo(text: "b", status: .doing), Todo(text: "c", status: .done)], [:], [])
    #expect(cards.map(\.lane) == [.inbox, .working, .done])
    #expect(cards.map(\.why) == ["Not started", "You're on it", "Done"])
  }

  @Test func theMostUrgentLiveSessionSpeaksForTheTask() {
    let todo = Todo(text: "Rate limit", status: .doing)
    let cards = build([todo], [todo.id: ["busy", "old", "asks"]],
                      [session("busy", .thinking), session("old", .ended(at: nil)), session("asks", .waiting(title: "?"))])
    #expect(cards.count == 1)
    #expect(cards[0].top?.id == "asks" && cards[0].lane == .needsYou)
    #expect(cards[0].sessions.map(\.id) == ["asks", "busy", "old"])
    // An ended session counts only when nothing on the task is live.
    #expect(build([todo], [todo.id: ["busy", "old"]], [session("busy", .thinking), session("old", .ended(at: nil))])[0].lane == .working)
    #expect(build([todo], [todo.id: ["old"]], [session("old", .ended(at: nil))])[0].why == "Session ended")
  }

  /// Several prompts at once: the longest waiting stays on top, so a new one doesn't slide in under the pointer.
  @Test func theLongestWaitingPromptStaysOnTop() {
    let todo = Todo(text: "x", status: .doing)
    let first = session("first", .waiting(title: "?"), activity: 10), later = session("later", .waiting(title: "?"), activity: 20)
    #expect(build([todo], [todo.id: ["later", "first"]], [later, first])[0].top?.id == "first")
    #expect(TaskBoard.ordered(build([], [:], [later, first]), in: .needsYou).map(\.title) == ["T-first", "T-later"])
  }

  @Test func anAttachedSessionThatIsGoneCountsAsEnded() {
    let todo = Todo(text: "x", status: .doing)
    let card = build([todo], [todo.id: ["gone"]], [])[0]
    #expect(card.lane == .needsYou && card.why == "Session ended" && card.top == nil)
  }

  @Test func aSessionWithNoTaskKeepsItsOwnCard() {
    let cards = build([], [:], [session("a"), session("b", .ended(at: nil))])
    #expect(cards.map(\.id) == ["session:a", "session:b"])
    // An old one nobody made a task of is history, not something to act on.
    #expect(cards.map(\.lane) == [.needsYou, .done])
    #expect(cards[0].title == "T-a" && cards[0].projectName == "acme")
  }

  /// An orphan entry (its to-do didn't load) must not hide its sessions.
  @Test func anEntryWithoutItsTodoIsIgnored() {
    #expect(build([], [UUID(): ["a"]], [session("a")]).map(\.id) == ["session:a"])
  }

  // MARK: Done must not hide new work

  @Test func aDoneTaskStaysDoneUntilSomethingNewHappens() {
    let todo = Todo(text: "x", status: .done)
    func lane(_ s: BoardCard, _ facts: SessionFacts) -> TaskLane { build([todo], [todo.id: ["s"]], [s], facts: ["s": facts], doneAt: at(100))[0].lane }
    #expect(lane(session(), said) == .done)
    #expect(lane(session(pill: .needsWork), SessionFacts(claudeSaid: "x", failedAt: at(50))) == .done)
    #expect(lane(session("s", .waiting(title: "?")), said) == .needsYou)
    #expect(lane(session(pill: .needsWork), SessionFacts(claudeSaid: "x", failedAt: at(150))) == .needsYou)
    #expect(lane(session("s", .thinking), SessionFacts(userAsked: "more", userAt: at(150))) == .working)
    #expect(lane(session("s", .thinking), SessionFacts(userAsked: "old", userAt: at(50))) == .done)
  }

  // MARK: Order, words, search

  @Test func theInboxPutsDueThenImportantThenNewFirst() {
    var due = Todo(text: "due", created: at(1)); due.due = at(5)
    var high = Todo(text: "high", created: at(2)); high.priority = .high
    let old = Todo(text: "old", created: at(3)), new = Todo(text: "new", created: at(4))
    #expect(TaskBoard.ordered(build([old, new, high, due], [:], []), in: .inbox, now: at(5)).map(\.title) == ["due", "high", "new", "old"])
  }

  @Test func whereYouLeftOff() {
    var todo = Todo(text: "Export", status: .doing); todo.addSubitem("Pick a format")
    func left(_ s: [BoardCard], _ f: SessionFacts) -> TaskLeft? { build([todo], [todo.id: s.map(\.id)], s, facts: ["s": f])[0].left }
    #expect(left([session()], said) == TaskLeft(label: "Claude", text: "Fixed. Open a PR?"))
    #expect(left([session("s", .thinking)], SessionFacts(next: "Load test")) == TaskLeft(label: "Next", text: "Load test"))
    #expect(left([], SessionFacts()) == TaskLeft(label: "Next", text: "Pick a format"))
    todo.subitems = []; todo.notes = "Slack said\nmore"
    #expect(left([session("s", .thinking)], SessionFacts(userAsked: "Add CSV")) == TaskLeft(label: "You asked", text: "Add CSV"))
    #expect(left([], SessionFacts()) == TaskLeft(label: "Notes", text: "Slack said"))
  }

  @Test func factsComeFromTheTranscript() {
    var timeline = SessionTimeline(root: nil)
    timeline.ingest(line: #"{"type":"user","uuid":"1","timestamp":"2026-12-01T10:00:00Z","message":{"role":"user","content":"Add a CSV export"}}"#)
    timeline.ingest(line: ##"{"type":"assistant","uuid":"2","timestamp":"2026-12-01T10:01:00Z","message":{"id":"m","role":"assistant","content":[{"type":"text","text":"```sh\nls\n```\n## **Done**, it `streams`.\nMore"}],"stop_reason":"end_turn"}}"##)
    let facts = SessionFacts(timeline)
    #expect(facts.claudeSaid == "Done, it streams.")
    #expect(facts.userAsked == "Add a CSV export" && facts.userAt != nil)
  }

  @Test func aPastedMessageKeepsAllOfItselfInTheNotes() {
    #expect(TaskBoard.split("  Fix it \n") == ("Fix it", ""))
    let two = "The export times out. Works under 5k rows.\nSeen twice."
    #expect(TaskBoard.split(two) == ("The export times out. Works under 5k rows.", two))
    let long = "This is a first sentence that is long enough. " + String(repeating: "word ", count: 40)
    #expect(TaskBoard.split(long).title == "This is a first sentence that is long enough.")
    let endless = String(repeating: "word ", count: 60)
    #expect(TaskBoard.split(endless).title.hasSuffix("…") && TaskBoard.split(endless).title.count <= 110)
  }

  @Test func filterAndSearch() {
    let a = Todo(text: "Bump the client")
    let cards = build([a], [:], [session("x", project: "docs")])
    #expect(TaskBoard.projects(cards).map(\.name) == ["docs", TaskBoard.noProject])
    #expect(TaskBoard.keeping(filter: "docs", in: cards) == "docs" && TaskBoard.keeping(filter: "gone", in: cards) == nil)
    #expect(TaskBoard.filtered(cards, by: TaskBoard.noProject).map(\.title) == ["Bump the client"])
    #expect(TaskBoard.search("FEAT/x", in: cards).map(\.title) == ["T-x"])
    #expect(TaskBoard.search("  ", in: cards).count == 2)
  }

  @Test func theSourceChoosesAmongSessionsNoTaskHas() {
    func at(_ place: BoardCard.Place, _ id: String) -> BoardCard {
      var card = session(id)
      card.place = place
      return card
    }
    let app = BoardCard.Place.claudeApp(id: "local_a", running: false)
    let cards = build([Todo(text: "Mine"), Todo(text: "Bare")], [:], [])
      + build([], [:], [session("studio"), at(.external("Warp"), "warp"), at(.nowhere, "over"), at(app, "app")])
    func titles(_ rule: (TaskCard) -> Bool) -> Set<String> { Set(cards.filter(rule).map(\.title)) }
    let glance: Set = ["Mine", "Bare", "T-studio", "T-warp", "T-over"], every = glance.union(["T-app"])
    #expect(titles(BoardSource.glance.shows) == glance)
    #expect(titles(BoardSource.claudeApp.shows) == ["Mine", "Bare", "T-app"])
    #expect(titles(BoardSource.all.shows) == every)
    // The pet never goes quiet about Glance's own.
    #expect(titles(BoardSource.glance.calls) == glance && titles(BoardSource.claudeApp.calls) == every && titles(BoardSource.all.calls) == every)
    // A task keeps its place whatever runs on it.
    let mine = Todo(text: "Mine"), owned = build([mine], [mine.id: ["app"]], [at(app, "app")])
    #expect(owned.count == 1 && BoardSource.allCases.allSatisfy { $0.shows(owned[0]) && $0.calls(owned[0]) })
  }

  @Test func countsLeaveOutWhatIsNotReadYet() {
    let cards = TaskBoard.cards(todos: [Todo(text: "mine", status: .doing)], info: [:], sessions: [session("a"), session("b", .thinking)], facts: [:])
    #expect(TaskBoard.openSessions(cards) == 2)
    #expect(cards.filter { $0.lane == .needsYou }.isEmpty)
  }

  // MARK: What's saved

  @Test func infoIsKeyedByTextAndTolerant() throws {
    let info = ["A": TaskInfo(sessions: [TaskSession(id: "s", name: "Clear name")], project: "/p", doneAt: at(1))]
    let data = try JSONEncoder().encode(info)
    #expect(String(decoding: data, as: UTF8.self).hasPrefix("{\"A\":{"))
    #expect(try JSONDecoder().decode([String: TaskInfo].self, from: data) == info)
    #expect(try JSONDecoder().decode([String: TaskInfo].self, from: Data(#"{"A":{"later":1}}"#.utf8)) == ["A": TaskInfo()])
  }

  // MARK: Start

  /// The message reaches `claude` whole and as one argument, whatever is in it, from each shell a Mac has.
  @Test(arguments: ["/bin/zsh", "/bin/bash", "/bin/sh"]) func startHandsOverTheWholeMessage(shell: String) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("task start '\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let text = "-p it's \"quoted\" $(touch pwned) `id` \\ $HOME !!\n\n" + String(repeating: "line of text é\n", count: 220) + "end"
    guard case .success(let message) = TaskStart.message(text) else { Issue.record("refused"); return }
    let file = folder.appendingPathComponent("m.txt")
    try message.write(to: file, atomically: true, encoding: .utf8)
    let fake = folder.appendingPathComponent("claude")
    try "#!/bin/sh\nprintf '%s|' \"$#\" > \"$OUT\"; printf '%s' \"$1\" >> \"$OUT\"\n".write(to: fake, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
    let out = folder.appendingPathComponent("out")
    let line = TaskStart.command(file: file.path, channel: false)
    #expect(!line.contains("\n") && line.utf8.count < 400)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: shell)
    process.arguments = ["-c", line]
    process.currentDirectoryURL = folder
    process.environment = ["PATH": folder.path + ":/usr/bin:/bin", "OUT": out.path, "HOME": folder.path]
    try process.run(); process.waitUntilExit()
    #expect(try String(contentsOf: out, encoding: .utf8) == "1|" + message)
    #expect(message == " " + text)
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("pwned").path))
  }

  @Test func startRefusesNothingAndTooMuch() {
    #expect(TaskStart.command(file: "/f", channel: true).hasSuffix(ChannelLaunch.flag.joined(separator: " ")))
    if case .success = TaskStart.message(" \n ") { Issue.record("an empty message started") }
    if case .success = TaskStart.message(String(repeating: "x", count: RecapText.promptKept + 1)) { Issue.record("too long, started") }
  }

  // MARK: Keys

  func key(_ c: String, _ code: UInt16 = 0, reply: Bool = false, focus: BoardKeys.Focus = .page) -> TaskKeys.Command? {
    TaskKeys.command(characters: c, keyCode: code, in: BoardKeys.Context(boardIsKey: true, plain: true, focus: focus, replyOpen: reply, fullKeyboardAccess: false))
  }

  @Test func keys() {
    #expect(key("d") == .done && key("r") == .startReply && key("\r", 36) == .open && key("5") == .toggleDone)
    #expect(key("2") == .move(.lane(1)) && key("n") == .move(.nextNeedingYou))
    #expect(key("\u{1b}", 53) == .close)
    // Typing elsewhere, or with a box open: letters are text.
    #expect(key("d", focus: .elsewhere) == nil && key("d", reply: true) == nil && key("d", focus: .replyBox) == nil)
  }

  @Test func movingThroughTheBoard() {
    let cards = build([Todo(text: "in")], [:], [session("w1", .waiting(title: "?"), activity: 1), session("w2", .waiting(title: "?"), activity: 2), session("e", .ended(at: nil))])
    func go(_ a: BoardKeys.Action, _ from: String?, done: Bool = false) -> String? { TaskKeys.selection(for: a, current: from, cards: cards, doneOpen: done) }
    let inbox = cards[0].id
    #expect(go(.next, nil) == inbox && go(.next, inbox) == "session:w1" && go(.next, "session:w2") == "session:w2")
    #expect(go(.next, "session:w2", done: true) == "session:e")
    #expect(go(.nextNeedingYou, "session:w2") == "session:w1" && go(.lane(1), nil) == "session:w1" && go(.lane(3), inbox) == inbox)
  }

  // MARK: Attached sessions stay

  @Test func anAttachedSessionOutlivesTheDoneLimit() {
    let sessions = (0..<(BoardEntries.doneKept + 5)).map { TrackedSession(id: "s\($0)", worktree: "/r", branch: nil, pid: nil, terminal: nil, task: nil, started: at(Double($0)), ended: at(Double($0))) }
    let tree = RepoTree(repo: "/r/.git", name: "r", main: "/r", worktrees: [], orphans: sessions)
    let plain = BoardEntries.merge(trees: [tree], links: [], waiting: [])
    #expect(plain.count == BoardEntries.doneKept && !plain.contains { $0.id == "s0" })
    let kept = BoardEntries.merge(trees: [tree], links: [], waiting: [], keeping: ["s0"])
    #expect(kept.contains { $0.id == "s0" } && kept.count == BoardEntries.doneKept + 1)
  }

  // MARK: The peek's keys

  @Test func keysOfThePeek() {
    #expect(key("o") == .leave && key("o", focus: .elsewhere) == nil && key("o", focus: .replyBox) == nil)
    #expect(key("\u{1b}", 53, focus: .replyBox) == .close && key("\u{1b}", 53, focus: .elsewhere) == nil)
  }

  @Test func keysWhileTheFieldIsWanted() {
    #expect(key("d", reply: true) == nil && key("j", reply: true) == nil && key("o", reply: true) == nil)
    #expect(key("\u{1b}", 53, reply: true) == .close)
  }

  @Test func lettersOfAFieldThatWentArentCommands() {
    func rests(_ since: Double?, _ code: UInt16 = 2) -> Bool { TaskKeys.isStillTyping(keyCode: code, sinceLastKey: since) }
    #expect(rests(0) && rests(0.9) && !rests(1.1) && !rests(nil))
    #expect(!rests(0.2, 53))
  }

  @Test func mSwitchesBetweenBoardAndMap() {
    #expect(key("m") == .map && key("m", focus: .elsewhere) == nil && key("m", reply: true) == nil)
  }

  @Test func escClosesOneThingAtATime() {
    #expect(TaskKeys.closing(starting: false, field: true, asking: true, peeking: true) == .field)
    #expect(TaskKeys.closing(starting: false, field: false, asking: true, peeking: true) == .asking)
    #expect(TaskKeys.closing(starting: true, field: true, peeking: true) == .start)
    #expect(TaskKeys.closing(starting: false, field: true, peeking: true) == .field)
    #expect(TaskKeys.closing(starting: false, field: false, peeking: true) == .peek)
    #expect(TaskKeys.closing(starting: false, field: false, peeking: false) == nil)
  }

  @Test func whilePeekingMovesSkipWhatHasNoSession() {
    let mine = Todo(text: "mine", status: .doing)
    let cards = build([Todo(text: "in"), mine], [:], [session("w", .waiting(title: "?")), session("t", .thinking)])
    func next(_ from: String?) -> String? { TaskKeys.selection(for: .next, current: from, cards: cards, doneOpen: false, peeking: true) }
    #expect(next(nil) == "session:w" && next("session:w") == "session:t" && next("session:t") == "session:t")
  }

  @Test func aWaitingCardSaysWhatItAsks() {
    var facts = said
    facts.ask = "Run npm test"
    #expect(build([], [:], [session("s", .waiting(title: "?"))], facts: ["s": facts])[0].left == TaskLeft(label: "Asks", text: "Run npm test"))
  }

  @Test func picturesLeaveATasksTitle() {
    #expect(build([Todo(text: "[Image #1] fix it"), Todo(text: "[Image #1]")], [:], []).map(\.title) == ["fix it", "[Image #1]"])
  }

  @Test func theHeaderCountsLiveSessionsByWhatTheyNeed() {
    let cards = build([], [:], [session("a", .waiting(title: "?")), session("b", .thinking), session("c", pill: .ready), session("d", .ended(at: nil))])
    #expect(TaskBoard.lanes(cards, facts: ["c": said]) == [.needsYou: 1, .working: 1, .ready: 1])
  }
}
