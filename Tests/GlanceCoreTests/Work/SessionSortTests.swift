import Foundation
import Testing
@testable import GlanceCore

@Suite struct SessionSortTests {
  typealias Todo = Captures.Todo
  let search = Todo(text: "Search across workspaces", status: .doing)

  func session(_ id: String, _ activity: Double, app: Bool = true, state: BoardState = .idle(since: Date(timeIntervalSince1970: 1)), pr: Bool = false,
               title: String? = nil) -> BoardCard {
    BoardCard(id: id, title: title ?? "T-" + id, project: "acme", branch: "feat/" + id, transcript: nil,
              place: app ? .claudeApp(id: "local_" + id, running: false) : .studio(surface: UUID()), state: state, pill: pr ? .ready : .inProgress,
              activity: Date(timeIntervalSince1970: activity))
  }
  func facts(_ standing: ClaudeAppSession.Standing?, _ said: String = "did it", needs: String? = nil) -> SessionFacts {
    var facts = SessionFacts(claudeSaid: said); facts.standing = standing; facts.needs = needs; return facts
  }
  func board(_ sessions: [(BoardCard, SessionFacts)], owned: [String] = [], todos: [Todo]? = nil) -> [TaskCard] {
    TaskBoard.cards(todos: todos ?? [search], info: [search.id.uuidString: TaskInfo(sessions: owned.map { TaskSession(id: $0) })], sessions: sessions.map(\.0),
                    facts: Dictionary(uniqueKeysWithValues: sessions.map { ($0.0.id, $0.1) }))
  }

  @Test func onlyLooseSessionsAreAskedAboutNewestFirst() {
    let cards = board([(session("old", 1), facts(.completed)), (session("new", 9), facts(.blocked, needs: "Pick a date")), (session("own", 5), facts(.blocked)),
                       (session("gone", 7, app: false, state: .ended(at: Date())), facts(nil))], owned: ["own"])
    let asked = SessionSort.asked(cards)
    #expect(asked.sessions.map(\.id) == ["new", "old"] && asked.tasks.map(\.id) == [search.id] && asked.leftOut == 0)
    #expect(asked.sessions[0].said == "Waiting on you: Pick a date" && asked.sessions[1].isFinished && !asked.sessions[0].isFinished)
    let many = SessionSort.asked(board((0..<93).map { (session("s\($0)", Double($0)), facts(.completed)) }))
    #expect(many.sessions.count == 80 && many.leftOut == 13 && many.sessions[0].id == "s92")
  }

  @Test func anUnreviewedOneOrAnOpenPRIsNotFinished() {
    let asked = SessionSort.asked(board([(session("review", 3), facts(.reviewReady)), (session("pr", 2, app: false, pr: true), facts(nil)), (session("done", 1), facts(.completed))]))
    #expect(asked.sessions.map(\.isFinished) == [false, false, true])
    let groups = SessionSort.groups(from: #"{"groups":[],"finished":[["s1","A"],["s2","B"],["s3","C"]]}"#, asked: asked)
    #expect(groups?.flatMap(\.picks).map(\.id) == ["done"])
  }

  @Test func thePromptHoldsNoSecretNotEvenACutOne() {
    let token = "ghp_" + String(repeating: "a", count: 36)
    #expect(!SessionSort.scrubbed("use \(token) please").contains("aaaa"))
    #expect(!SessionSort.scrubbed(String(repeating: "word ", count: 36) + "is " + token).contains("ghp"))
    #expect(SessionSort.scrubbed("deploy with ghp_aaaaaaa…") == "deploy with…") // cut before it got here
    #expect(!SessionSort.scrubbed(String(repeating: "x", count: 190) + " ghp_aaaaaa").contains("ghp"))
    #expect(SessionSort.scrubbed("two\nlines") == "two lines")
    let cards = board([(session("a", 1, title: "Key API_KEY=abc123"), facts(.blocked, needs: "Authorization: Bearer abc"))])
    let prompt = SessionSort.prompt(SessionSort.asked(cards))
    #expect(!prompt.contains("abc") && prompt.contains("t1 · Search across workspaces") && prompt.contains("s1 · Key API_KEY="))
  }

  @Test func notTheUsersNotesOrWords() {
    var todo = facts(nil, ""); todo.claudeSaid = nil; todo.userAsked = "my private words"
    #expect(!SessionSort.prompt(SessionSort.asked(board([(session("a", 1, app: false), todo)]))).contains("private"))
  }

  @Test func notTheCommandItRuns() {
    let tool = RunningTool(id: "t", name: "Bash", detail: "deploy --to production", since: nil)
    let asked = SessionSort.asked(board([(session("a", 1, app: false, state: .tool(tool)), facts(nil))]))
    #expect(asked.sessions[0].said == "Working" && !SessionSort.prompt(asked).contains("deploy"))
  }

  let five = (1...5).map { SessionSort.Loose(id: "id\($0)", title: "Title \($0)", project: nil, branch: nil, said: "", isFinished: $0 == 5) }
  func parse(_ text: String) -> [SessionSort.Group]? {
    SessionSort.groups(from: text, asked: .init(sessions: five, tasks: [.init(id: search.id, title: search.text)], leftOut: 0))
  }

  @Test func theAnswerIsCheckedBeforeItShows() throws {
    let groups = try #require(parse("""
    Here you go: ```json
    {"groups":[{"name":"Offline\\nmode","sessions":[["s1","Open offline"],["s2","","copy"],["s99","No such"],["s1","Again"],7]},
      {"name":"  ","sessions":[["s3","Lost"]]},{"name":"Empty","sessions":[]},{"task":"t9","sessions":[["s3","x"]]},
      {"task":"t1","sessions":[["s1","Taken"],["s3","Ranking"]]},{"name":"search ACROSS workspaces","sessions":["s4"]}],
     "finished":[["s4","Taken"],["s5","Postcodes"]]}
    ```
    """))
    #expect(groups.map(\.title) == ["Offline mode", "Search across workspaces", "Finished"])
    #expect(groups[0].picks == [.init(id: "id1", name: "Open offline", was: "Title 1"), .init(id: "id2", name: "Title 2", was: "Title 2", isCopy: true)])
    #expect(groups[1].picks.map(\.id) == ["id3", "id4"] && groups[1].goal == .task(.init(id: search.id, title: search.text)))
    #expect(groups[2].picks.map(\.name) == ["Postcodes"])
    #expect(parse("Sorry, I can't.") == nil && parse(#"{"other":1}"#) == nil && parse(#"{"groups":[]}"#) == [])
    #expect(parse(#"{"groups":[{"name":"\#(String(repeating: "n", count: 200))","sessions":[["s1","a"]]}]}"#)?[0].title.count == 80)
  }

  @Test func theNumbersMeanWhatWasAsked() {
    let before = [(session("a", 9), facts(.completed)), (session("b", 5), facts(.completed))]
    let asked = SessionSort.asked(board(before))
    // While Claude thinks, b moves to the top and a new one comes in.
    let now = board([(session("c", 30), facts(.completed)), (session("b", 20), facts(.completed)), (session("a", 9), facts(.completed))])
    let groups = SessionSort.groups(from: #"{"groups":[{"name":"First","sessions":[["s1","A"]]},{"name":"Second","sessions":[["s2","B"]]}]}"#, asked: asked)!
    #expect(SessionSort.current(groups, on: now).map { $0.picks.map(\.id) } == [["a"], ["b"]])
  }

  @Test func anOldProposalDropsWhatChanged() {
    let groups = [SessionSort.Group(goal: .new("New"), picks: [.init(id: "a", name: "A", was: "a"), .init(id: "own", name: "O", was: "o"), .init(id: "gone", name: "G", was: "g")]),
                  .init(goal: .task(.init(id: search.id, title: search.text)), picks: [.init(id: "b", name: "B", was: "b")]),
                  .init(goal: .finished, picks: [.init(id: "f", name: "F", was: "f"), .init(id: "again", name: "R", was: "r")])]
    let sessions = [(session("a", 1), facts(.blocked)), (session("own", 1), facts(.blocked)), (session("b", 1), facts(.blocked)), (session("f", 1), facts(.completed)),
                    (session("again", 1, state: .thinking), facts(nil))]
    #expect(SessionSort.current(groups, on: board(sessions, owned: ["own"])).map { $0.picks.map(\.id) } == [["a"], ["b"], ["f"]])
    var done = search; done.status = .done
    #expect(SessionSort.current(groups, on: board(sessions, todos: [done])).map(\.title) == ["New", "Finished"])
  }
}
