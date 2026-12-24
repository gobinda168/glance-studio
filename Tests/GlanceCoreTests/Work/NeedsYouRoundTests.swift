import Foundation
import Testing
@testable import GlanceCore

private let mine = "11111111-1111-1111-1111-111111111111", other = "22222222-2222-2222-2222-222222222222"

private func screen(_ fixture: String) throws -> DialogScreen {
  let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/prompts/\(fixture).txt")
  return try #require(PromptScreen.parse(try String(contentsOf: url, encoding: .utf8)))
}

@Suite struct NeedsYouRoundTests {
  let now = Date(timeIntervalSince1970: 1_000_000)

  func dialog(_ question: String = "Go on?", labels: [String] = ["Yes", "No"], ticked: Bool? = nil, selected: Int = 0) -> DialogScreen {
    DialogScreen(question: question, detail: [], options: labels.enumerated().map {
      PromptOption(number: $0 + 1, label: $1, note: nil, checked: ticked) }, selected: selected)
  }
  func prompt(_ screen: DialogScreen, call: String = "c1", surface: String = "A") -> PendingPrompt {
    PendingPrompt(surface: surface, cwd: "/w/acme", call: ToolCall(id: call, name: "Bash", input: .object([:])), screen: screen,
                  created: now, transcript: nil)
  }
  func card(_ id: String, _ state: BoardState = .idle(since: nil), pill: ProofPill = .inProgress, activity: Double = 0) -> BoardCard {
    BoardCard(id: id, title: "T-" + id, project: "acme", transcript: "/t/\(id).jsonl", place: .studio(surface: UUID()), state: state,
              pill: pill, activity: Date(timeIntervalSince1970: activity))
  }
  func item(_ id: String, _ prompt: PendingPrompt? = nil, said: String? = "Done.") -> NeedsYouItem {
    NeedsYouItem(session: card(id), title: id, reason: prompt == nil ? .replied : .prompt, why: "", said: said, prompt: prompt)
  }
  func waiting(_ todos: [Captures.Todo] = [], _ links: [UUID: [String]] = [:], _ sessions: [BoardCard], facts: [String: SessionFacts] = [:],
               unclaimed: [PendingPrompt] = []) -> [NeedsYouItem] {
    let said = SessionFacts(claudeSaid: "x", userAsked: "y")
    let all = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, facts[$0.id] ?? said) })
    let info = Dictionary(uniqueKeysWithValues: links.map { ($0.uuidString, TaskInfo(sessions: $1.map { TaskSession(id: $0) })) })
    return TaskBoard.waiting(TaskBoard.cards(todos: todos, info: info, sessions: sessions, facts: all), facts: all, prompts: [:],
                             unclaimed: unclaimed)
  }

  // MARK: The queue

  @Test func theOrderIsTheSpecsAndTheLongestWaitGoesFirst() {
    let todo = Captures.Todo(text: "Old work", status: .doing)
    var blocked = SessionFacts(claudeSaid: "x"); blocked.standing = .blocked; blocked.needs = "The key"
    let items = waiting([todo], [todo.id: ["ended"]],
                        [card("replied-new", activity: 9), card("replied-old", activity: 2), card("ended", .ended(at: nil)), card("blocked"),
                         card("failed", pill: .needsWork), card("asks-new", .waiting(title: "?"), activity: 8),
                         card("asks-old", .waiting(title: "?"), activity: 3), card("busy", .thinking), card("loose-ended", .ended(at: nil))],
                        facts: ["blocked": blocked])
    #expect(items.map(\.id) == ["asks-old", "asks-new", "failed", "blocked", "ended", "replied-old", "replied-new"])
    #expect(items[3].needs == "The key")
  }

  @Test func endedSessionsStayOutWhileSomethingOnTheTaskRuns() {
    let todo = Captures.Todo(text: "Rate limit", status: .doing)
    let items = waiting([todo], [todo.id: ["old", "live", "older"]], [card("old", .ended(at: nil)), card("live"), card("older", .ended(at: nil))])
    #expect(items.map(\.id) == ["live"] && items[0].title == "Rate limit" && items[0].isOneOfSeveral)
  }

  @Test func aNewEmptySessionDoesNotAskForAnything() {
    #expect(waiting([], [:], [card("new")], facts: ["new": SessionFacts()]).isEmpty)
  }

  @Test func aPromptWithNoSessionIsStillThere() {
    let items = waiting([], [:], [], unclaimed: [prompt(dialog(), surface: UUID().uuidString)])
    #expect(items.count == 1 && items[0].title == "acme" && items[0].isUnclaimed)
    #expect(BoardPromptGuard.way(items[0].prompt!, session: items[0].id) == .open)
  }

  // MARK: One at a time

  @Test func newOnesOnlyJoinTheList() {
    var round = NeedsYouRound()
    let elsewhere1 = round.update([item("a")], now: now)
    #expect(!elsewhere1)
    let elsewhere2 = round.update([item("b", prompt(dialog())), item("a")], now: now + 1)
    #expect(!elsewhere2)
    #expect(round.current?.id == "a" && round.others.map(\.id) == ["b"])
    #expect(!round.isPaused(now + 1))
  }

  @Test func nothingCanBeAnsweredRightAfterAChange() {
    var round = NeedsYouRound()
    let a = item("a", prompt(dialog())), b = item("b", prompt(dialog(), surface: "B"))
    _ = round.update([a, b], now: now)
    #expect(round.isPaused(now + 0.5) && !round.isPaused(now + 0.7))
    round.answered(a, now: now + 1)
    #expect(round.current?.id == "b" && round.isPaused(now + 1.5) && !round.isPaused(now + 1.7))
    // The same session's next dialog: another call, or the same call's next question.
    _ = round.update([item("b", prompt(dialog(), call: "c2", surface: "B"))], now: now + 3)
    #expect(round.isPaused(now + 3.5))
    _ = round.update([item("b", prompt(dialog("Which colour?"), call: "c2", surface: "B"))], now: now + 5)
    #expect(round.isPaused(now + 5.5))
  }

  @Test func ticksAndTheHighlightAreNotAChange() {
    var round = NeedsYouRound()
    _ = round.update([item("a", prompt(dialog(ticked: false)))], now: now)
    let elsewhere3 = round.update([item("a", prompt(dialog(ticked: true, selected: 1)))], now: now + 1)
    #expect(!elsewhere3)
    #expect(!round.isPaused(now + 1) && round.current?.prompt?.screen.options[0].checked == true)
  }

  @Test func answeredSomewhereElse() {
    var round = NeedsYouRound()
    _ = round.update([item("a", prompt(dialog())), item("b")], now: now)
    let elsewhere4 = round.update([item("b")], now: now + 1)
    #expect(elsewhere4)
    #expect(round.current?.id == "b")
    // Not when this panel answered it.
    round.answered(item("b"), now: now + 2)
    let elsewhere5 = round.update([item("b")], now: now + 3)
    #expect(!elsewhere5 && round.current == nil)
    // Its answer did nothing: it's back.
    let elsewhere6 = round.update([item("b")], now: now + 8)
    #expect(!elsewhere6 && round.current?.id == "b")
  }

  @Test func aNewReplyComesBackAtOnce() {
    var round = NeedsYouRound()
    _ = round.update([item("a", said: "One")], now: now)
    round.answered(item("a", said: "One"), now: now)
    _ = round.update([item("a", said: "Two")], now: now + 1)
    #expect(round.current?.said == "Two")
  }

  @Test func aPromptThatGetsItsSessionIsTheSameOne() {
    var round = NeedsYouRound()
    _ = round.update([item("prompt:A", prompt(dialog()))], now: now)
    let elsewhere7 = round.update([item("z", prompt(dialog(), surface: "B")), item("a", prompt(dialog()))], now: now + 1)
    #expect(!elsewhere7)
    #expect(round.current?.id == "a")
  }

  @Test func laterGoesToTheEndAndStays() {
    var round = NeedsYouRound()
    let all = [item("a"), item("b"), item("c")]
    _ = round.update(all, now: now)
    round.putOff(now: now)
    #expect(round.current?.id == "b" && round.queue.map(\.id) == ["b", "c", "a"])
    _ = round.update(all, now: now + 1)
    #expect(round.queue.map(\.id) == ["b", "c", "a"])
    round.move(-1, now: now)
    #expect(round.current?.id == "a")
    round.pick("c", now: now)
    #expect(round.current?.id == "c")
  }

  // MARK: What may be answered here

  func real(_ screen: DialogScreen, _ call: ToolCall, from session: String = mine) -> PendingPrompt {
    PendingPrompt(surface: "A", cwd: "/w/acme", call: call, screen: screen, created: now, transcript: "/p/\(session).jsonl")
  }
  let plan = ToolCall(id: "t", name: "ExitPlanMode", input: .object(["plan": .string("1. Add world")]))
  func ask(_ screen: DialogScreen) -> ToolCall {
    ToolCall(id: "t", name: "AskUserQuestion", input: .object(["questions": .array([.object(["question": .string(screen.question ?? "")])])]))
  }

  @Test func aPlanAndAMultiSelectAreAnsweredHere() throws {
    let planned = real(try screen("plan"), plan)
    #expect(BoardPromptGuard.way(planned, session: mine) == .dialog && BoardPromptGuard.plan(planned) == "1. Add world")
    let boxes = try screen("question-multiselect")
    #expect(BoardPromptGuard.way(real(boxes, ask(boxes)), session: mine) == .dialog)
  }

  /// A call that asked several questions ends on a page with no key hints, and none of its questions.
  @Test func theAnswersReviewIsSubmittedHere() throws {
    let review = try screen("question-multi-submit"), call = ask(try screen("question-single"))
    #expect(review.kind == nil)
    #expect(BoardPromptGuard.way(real(review, call), session: mine) == .dialog)
    #expect(BoardPromptGuard.way(real(review, call, from: other), session: mine) == .open)
    #expect(BoardPromptGuard.way(real(review, plan), session: mine) == .open)
  }

  /// Two sessions in one folder: the call can be the other one's, and its plan would be shown above this one's Yes.
  @Test func anotherSessionsPlanIsNeverShownAsThisOnes() throws {
    let theirs = real(try screen("plan"), plan, from: other)
    #expect(BoardPromptGuard.way(theirs, session: mine) == .open)
    #expect(BoardPromptGuard.dialogRefusal(.option(1), shown: theirs, session: mine, linked: mine, live: theirs, screen: theirs.screen) == .notReadable)
    // Nor a plan call the book gave to a split that shows a permission.
    #expect(BoardPromptGuard.way(real(try screen("permission-edit"), plan), session: mine) == .open)
    #expect(BoardPromptGuard.way(real(try screen("plan"), ToolCall(id: "t", name: "ExitPlanMode", input: .object([:]))), session: mine) == .open)
  }

  @Test func theDialogMustStillBeTheOneShown() throws {
    let shown = real(try screen("plan"), plan)
    func refusal(_ answer: PromptAnswer = .option(1), linked: String? = mine, live: PendingPrompt? = nil, on screen: DialogScreen?) -> BoardPromptGuard.Refusal? {
      BoardPromptGuard.dialogRefusal(answer, shown: shown, session: mine, linked: linked, live: live ?? shown, screen: screen)
    }
    #expect(refusal(on: shown.screen) == nil)
    #expect(refusal(linked: other, on: shown.screen) == .sessionChanged)
    #expect(refusal(on: nil) == .screenUnread)
    #expect(refusal(on: try screen("question-single")) == .screenChanged)
    #expect(refusal(live: real(shown.screen, ToolCall(id: "t2", name: "ExitPlanMode", input: plan.input)), on: shown.screen) == .callChanged)
  }

  @Test func submitNeedsTheTicksThatWereDrawn() throws {
    let before = try screen("question-multiselect"), after = try screen("question-multiselect-space")
    let shown = real(before, ask(before))
    func refusal(_ answer: PromptAnswer) -> BoardPromptGuard.Refusal? {
      BoardPromptGuard.dialogRefusal(answer, shown: shown, session: mine, linked: mine, live: shown, screen: after)
    }
    #expect(before.options != after.options)
    #expect(refusal(.submit) == .screenChanged && refusal(.toggle(2)) == nil)
  }

  /// The same call's next question must not get words typed for the one before it.
  @Test func wordsAreKeptByQuestion() {
    let one = item("a", prompt(dialog("Which colour?"))), two = item("a", prompt(dialog("Which size?")))
    #expect(one.draftKey != two.draftKey && one.draftKey == item("a", prompt(dialog("Which colour?", selected: 1))).draftKey)
    #expect(item("a").draftKey == "a")
  }

  /// A long message is cut to its end; the cut mustn't leave half a token behind.
  @Test func aLongMessageIsScrubbedBeforeItIsCut() throws {
    let token = "ghp_" + String(repeating: "a", count: 40)
    let text = "Set it to " + token + " " + String(repeating: "x", count: SessionFacts.messageLimit - 12)
    let line = try JSONSerialization.data(withJSONObject: [
      "type": "assistant", "uuid": "u", "timestamp": "2026-12-23T10:00:00.000Z",
      "message": ["role": "assistant", "content": [["type": "text", "text": text]]]])
    var timeline = SessionTimeline(root: nil)
    timeline.ingest(lines: [String(decoding: line, as: UTF8.self)])
    let message = try #require(SessionFacts(timeline).message)
    #expect(message.hasPrefix("…") && message.count <= SessionFacts.messageLimit + 1 && !message.contains("aaaa"))
  }

  @Test func theExplanationNeverGetsASecret() {
    let token = "ghp_" + String(repeating: "a", count: 40)
    let long = String(repeating: "x", count: NeedsYouExplain.limit - 10)
    let text = NeedsYouExplain.prompt(item("a", said: token + long))
    #expect(!text.contains("aaaaaaaa") && text.contains("<claude_said>"))
  }
}
