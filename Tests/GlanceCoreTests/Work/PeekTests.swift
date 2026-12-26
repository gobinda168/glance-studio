import Foundation
import Testing
@testable import GlanceCore

@Suite struct PeekTests {
  func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

  func session(_ id: String = "s", _ state: BoardState = .idle(since: nil), checks: [BoardCheckDot.Result] = [], pr: BoardPR? = nil) -> BoardCard {
    BoardCard(id: id, title: id, project: "acme", place: .studio(surface: UUID()), state: state, pill: .inProgress,
              dots: checks.isEmpty ? [] : [BoardEnvironmentDots(environment: "local", checks: checks.map { BoardCheckDot(name: "c", result: $0) })],
              pr: pr, activity: at(0))
  }
  func card(_ id: String, _ sessions: [BoardCard]) -> TaskCard {
    TaskCard(id: id, todo: nil, title: id, project: nil, projectName: nil, sessions: sessions,
             need: TaskNeed(lane: .needsYou, rank: 3, why: ""), left: nil, doneAt: nil)
  }
  func note(_ kind: ProofNote.Kind, _ text: String) -> ProofNote { ProofNote(kind: kind, text: text, at: at(0)) }

  // MARK: Which session

  @Test func thePeekStaysOnItsSession() {
    let on = Peek.Target(card: "t", session: "a")
    #expect(Peek.follow(on, in: [card("t", [session("b", .waiting(title: "?")), session("a")])]) == on)
  }

  @Test func thePeekFollowsASessionToItsNewCard() {
    #expect(Peek.follow(.init(card: "session:a", session: "a"), in: [card("todo", [session("a")])]) == .init(card: "todo", session: "a"))
  }

  @Test func aSessionThatWentGivesWayToTheCardsNext() {
    #expect(Peek.follow(.init(card: "t", session: "old"), in: [card("t", [session("new")])]) == .init(card: "t", session: "new"))
    #expect(Peek.follow(.init(card: "t", session: "old"), in: [card("t", [])]) == nil)
    #expect(Peek.follow(.init(card: "t", session: "old"), in: []) == nil)
  }

  // MARK: Code, Test, PR, Merge

  func states(_ steps: [Peek.Step]) -> [Peek.Step.State] { steps.map(\.state) }

  @Test func nothingDoneYetHasNoSteps() {
    #expect(Peek.steps(session("s", .thinking), files: 0, lane: .working).isEmpty)
    #expect(Peek.steps(session("s", checks: [.notRun]), files: 0, lane: .needsYou).isEmpty)
  }

  @Test func codeIsntTickedWhileItWorksOrWaits() {
    #expect(states(Peek.steps(session("s", .thinking), files: 2, lane: .working)) == [.done, .none, .none, .none])
    func running(_ name: String, _ detail: String) -> BoardState { .tool(RunningTool(id: "t", name: name, detail: detail, since: nil)) }
    #expect(states(Peek.steps(session("s", running("Edit", "a.swift")), files: 2, lane: .working)) == [.now, .none, .none, .none])
    #expect(states(Peek.steps(session("s", running("Bash", "swift test")), files: 2, lane: .working)) == [.done, .now, .none, .none])
    #expect(Peek.steps(session(), files: 1, lane: .needsYou)[0] == Peek.Step("Code", "1 file", .done))
  }

  @Test func testIsTickedOnlyWhenEveryCheckPassed() {
    #expect(Peek.steps(session("s", checks: [.passed, .notRun]), files: 0, lane: .needsYou)[1] == Peek.Step("Test", "1 of 2", .none))
    #expect(Peek.steps(session("s", checks: [.passed, .passed]), files: 0, lane: .needsYou)[1].state == .done)
    #expect(Peek.steps(session("s", checks: [.passed, .failed]), files: 0, lane: .needsYou)[1].state == .bad)
  }

  @Test func thePullRequestAndTheMerge() {
    let open = Peek.steps(session("s", pr: BoardPR(number: 4, merged: false, checks: .passing)), files: 0, lane: .ready)
    #expect(open[1].note == "not seen" && open[2] == Peek.Step("PR", "#4", .done) && open[3] == Peek.Step("Merge", "your turn", .yours))
    #expect(Peek.steps(session("s", pr: BoardPR(number: 4, merged: false, checks: .failing)), files: 0, lane: .needsYou)[2].state == .bad)
    #expect(Peek.steps(session("s", pr: BoardPR(number: 4, merged: true, checks: .failing)), files: 0, lane: .done)[3].state == .done)
  }

  // MARK: Lines

  @Test func aFixHidesTheProblemBeforeItAndNotOneAfter() {
    #expect(Peek.lines(session(), notes: [note(.problem, "p"), note(.resolved, "r"), note(.found, "f")]).map(\.label) == ["Fixed"])
    #expect(Peek.lines(session(), notes: [note(.resolved, "r"), note(.problem, "old"), note(.problem, "p")]).map(\.text) == ["p"])
    #expect(Peek.lines(session(), notes: [note(.problem, "p"), note(.found, "f")]).map(\.label) == ["Problem", "Found"])
  }

  @Test func whatItRunsComesFirstAndClaudesWordsOnlyWithoutNotes() {
    let tool = RunningTool(id: "t", name: "Bash", detail: "npm test", since: nil)
    #expect(Peek.lines(session("s", .tool(tool)), notes: []) == [Peek.Line(label: "Doing", text: "npm test", bad: false)])
    let facts = SessionFacts(claudeSaid: "Done. Open a PR?")
    #expect(Peek.said(session(), notes: [], facts: facts) == "Done. Open a PR?")
    #expect(Peek.said(session(), notes: [note(.found, "f")], facts: facts) == nil)
    #expect(Peek.said(session("s", .waiting(title: "?")), notes: [], facts: facts) == nil && Peek.said(session("s", .thinking), notes: [], facts: facts) == nil)
    // A note that shows no line (what it tried) doesn't silence Claude.
    #expect(Peek.said(session(), notes: [note(.tried, "t")], facts: facts) != nil)
  }

  // MARK: Answers

  @Test func shortNamesOnlyWhereTheyCantMislead() {
    let usual = Peek.short(["Yes", "Yes, and don't ask again for npm test", "No"])
    #expect(usual?.names == ["Yes", "Always", "No"] && usual?.always == "don't ask again for npm test")
    #expect(Peek.short(["Yes", "No"])?.names == ["Yes", "No"])
    #expect(Peek.short(["Yes", "Yes, for this folder", "Yes, for this session", "No"]) == nil)
    #expect(Peek.short(["Yes", "Yes, and don't ask again", "Something new", "No"]) == nil)
    #expect(Peek.short(["Blue", "Green"]) == nil)
  }

  // MARK: Titles

  @Test func pastedPicturesLeaveTheTitle() {
    #expect(SessionName.clean("[Image #1] [Image #22] fix the top bar [Image #3]") == "fix the top bar")
    #expect(SessionName.fallback("abcdef1234", task: "[Image #1]") == "session abcdef12")
    // Cleaned before the cut at 60.
    #expect(SessionName.fallback("s", task: "[Image #1] " + String(repeating: "a", count: 55)) == String(repeating: "a", count: 55))
  }
}
