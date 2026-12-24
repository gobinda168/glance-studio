import Foundation
import Testing
@testable import GlanceCore

private let now = Date(timeIntervalSince1970: 1_791_536_400)

private func notice(_ source: Notice.Source, _ kind: Notice.Kind, title: String, place: String? = nil, _ preview: String,
                    target: Notice.Target = .none, people: [String] = [], meta: [String: String] = [:],
                    actions: [Notice.Action]? = nil, more: [Notice.Action]? = nil) -> Notice {
  Notice(id: "n", source: source, kind: kind, title: title, place: place, preview: preview, date: now, threadKey: "t",
         target: target, people: people, meta: meta, actions: actions, moreActions: more)
}

private func prompt(_ tool: String, _ input: [String: JSONValue] = [:], question: String? = "Do you want to proceed?",
                    options: [(String, Bool?)], submitAfter: Int? = nil) -> PendingPrompt {
  let rows = options.enumerated().map { PromptOption(number: $0 + 1, label: $1.0, note: nil, checked: $1.1) }
  return PendingPrompt(surface: "S", cwd: "/Users/me/acme-api", call: ToolCall(id: "c", name: tool, input: .object(input)),
                       screen: DialogScreen(question: question, detail: [], options: rows, selected: 0, submitAfter: submitAfter),
                       created: now)
}

@Test func aMessageShowsWhoWroteTheirWordsAndReply() {
  let slack = notice(.slack, .slackDM, title: "Riya Sen", place: "DM", "Could you look?",
                     target: .slack(team: "T", notificationID: nil, channel: nil), people: ["Riya Sen"])
  let face = CardFace.of(slack, canReply: true)
  #expect(face.level == .wrote && face.who == "Riya Sen" && face.session == "Direct message" && face.said == "Could you look?")
  #expect(face.replies && face.explains && face.isLater && face.keys == [.reply, .open])
  #expect(face.open?.title == "Open in Slack" && !face.onlyOpens)
  #expect(CardFace.of(slack).onlyOpens)
}

@Test func gitHubNeverNamesTheWrongPersonAsTheOneWhoAsked() {
  let pull = Notice.Target.pullRequest(repository: "acme/web", number: 482, path: nil, line: nil)
  let review = CardFace.of(notice(.github, .githubReviewRequested, title: "nina", place: "acme/web #482", "Looks odd here",
                                  target: pull, people: ["nina"], meta: ["subject": "Rotate tokens"]))
  #expect(review.who == "acme/web #482" && review.title == "Your review is asked for" && review.said == "Rotate tokens")
  let comment = CardFace.of(notice(.github, .githubComment, title: "nina", place: "acme/web #482", "Looks odd here",
                                   target: pull, people: ["nina"], meta: ["subject": "Rotate tokens"]))
  #expect(comment.who == "nina" && comment.session == "acme/web #482" && comment.said == "Looks odd here")
  let failed = CardFace.of(notice(.github, .githubCIFailed, title: "e2e failed", place: "acme/web #482", "Checks failed", target: pull,
                                  meta: ["subject": "e2e failed"]))
  #expect(failed.level == .rest && failed.status == .failed && failed.title == "e2e failed" && failed.onlyOpens && failed.isInline)
}

@Test func aSessionOnlyWaitingHasNothingToPickAndOpensItsTerminal() {
  let face = CardFace.of(TerminalNotices.notice(surface: "S", cwd: "/x/acme", title: "Claude Code",
                                                body: "Claude is waiting for your input", at: now), session: "Safari logouts")
  #expect(face.level == .asks && face.status == .asks && face.who == "acme" && face.session == "Safari logouts")
  #expect(face.title == "Claude is waiting for your input" && face.onlyOpens && face.isInline && face.keys == [.open] && face.isLater)
  // Glance's own word has no terminal to open.
  let own = CardFace.of(ChannelNotices.message(id: "o", label: "Glance", surface: nil, cwd: nil, title: "Couldn't hear you", body: nil, date: now))
  #expect(own.who == "Glance" && own.open == nil && own.body == nil)
}

@Test func ticketsAskInOneSentence() {
  let move = notice(.tickets, .ticketSuggestion, title: "GL-142", place: "PR #483 merged", "Checkout fails",
                    target: .link(URL(string: "https://x.dev")!),
                    actions: [.init(id: "move:1", title: "Move to Done"), .init(id: "snooze:a", title: "Not now")],
                    more: [.init(id: "mute", title: "Don't ask for this ticket")])
  let face = CardFace.of(move)
  #expect(face.title == "PR #483 merged. Move it to Done?" && face.session == "Checkout fails")
  #expect(face.menu.map(\.title) == ["Open ticket", "Don't ask for this ticket"] && face.keys == [.choice(0), .choice(1)])
  let moved = CardFace.of(notice(.tickets, .ticketMoved, title: "GL-1", place: "Moved to Done", "By you · Title",
                                 meta: ["about": "Title", "reason": "By you"], actions: [.init(id: "undo:1", title: "Undo")]))
  #expect(moved.session == "Title" && moved.body == "By you" && moved.isInline)
}

@Test func automationsAskFailAndStop() {
  let ref = AutomationRunRef(automation: "ci", run: "1")
  let plan = AutomationStepPlan(step: "comment", work: .shell("gh pr comment 1"), cwd: "/tmp", stdin: nil, outward: true)
  let parked = CardFace.of(AutomationNotices.parked(name: "Fix red CI", ref: ref, plan: plan, date: now))
  #expect(parked.level == .asks && parked.title == "Run the step “comment”?" && parked.code == "gh pr comment 1")
  #expect(parked.listsAnswers && parked.mainAnswer == 0 && parked.answers.count == 3)
  let failed = CardFace.of(AutomationNotices.failed(name: "Digest", ref: ref, step: "send", output: "smtp: 535\n", status: .failed, date: now))
  #expect(failed.title == "Failed at “send”" && failed.code == "smtp: 535" && failed.status == .failed && failed.level == .rest)
  let start = CardFace.of(AutomationNotices.couldNotStart(name: "Digest", automation: "d", trigger: "GitHub",
                                                          problems: [AutomationProblem("branch", "is empty")], date: now))
  #expect(start.title == "Couldn't start from GitHub" && start.body == "branch: is empty" && start.code == nil)
}

@Test func aPermissionIsRowsWithItsOwnKeys() {
  let face = CardFace.of(prompt("Bash", ["command": "pnpm test"], options: [("Yes", nil), ("Yes, and don't ask again", nil), ("No", nil)]),
                         session: "Rotate tokens")
  #expect(face.who == "acme-api" && face.title == "Run this command?" && face.code == "pnpm test" && face.level == .asks)
  #expect(face.listsAnswers && face.mainAnswer == 0 && face.answers.map(\.key) == [.allow, nil, .deny])
  #expect(face.keys == [.allow, .deny, .open] && face.field == "Or tell Claude what to do instead" && face.isLater)
  #expect(CardFace.of(prompt("mcp__x", options: [("Yes", nil), ("No", nil)])).title == "Let Claude use mcp__x?")
}

@Test func anEditNamesTheFileInItsProject() {
  let face = CardFace.of(prompt("Write", ["file_path": "/Users/me/acme-api/src/a.ts", "content": "x"], options: [("Yes", nil), ("No", nil)]))
  #expect(face.edit == CardFace.Edit(path: "src/a.ts", added: 1, removed: 0))
}

@Test func ticksHaveSubmitAndAPlanHasNoDefault() {
  let ticks = CardFace.of(prompt("AskUserQuestion", question: "Which?", options: [("Unit", true), ("Load", false)], submitAfter: 1))
  #expect(ticks.submits && ticks.listsAnswers && ticks.mainAnswer == nil && ticks.answers.map(\.ticked) == [true, false] && !ticks.hears)
  let plan = CardFace.of(prompt("ExitPlanMode", ["plan": "1. a"], question: "Would you like to proceed?", options: [("Yes, and accept edits", nil), ("No, keep planning", nil)]))
  #expect(plan.plan == "1. a" && plan.mainAnswer == nil && plan.field == "Or say what should change")
}

@Test func aSessionsQuestionStaysAndANudgeOnlyWaits() {
  let session = ChannelBook.Session(id: 1, label: "acme", projectDir: "/x/acme", surface: "S", channel: true, assistant: false, now: now)
  let ask = ChannelBook.Card(id: "a", session: 1, kind: .question(choices: ["Redis", "Postgres"], allowText: true), title: "Which?", body: nil, created: now)
  let face = CardFace.of(ask, from: session, name: "Safari logouts")
  #expect(face.level == .asks && face.hearsAnywhere && face.hears && face.open == .terminal && face.keys == [.choice(0), .choice(1), .open])
  let nudge = CardFace.of(ChannelBook.Card(id: "b", session: 1, kind: .nudge(actions: ["Open PR"]), title: "Done", body: nil, created: now), from: session)
  #expect(nudge.level == .rest && nudge.waits && nudge.field == "Message acme" && nudge.status == .age(now))
  let water = ChannelBook.Session(id: 2, label: "drink", projectDir: "/Users/me/Library/Application Support/Glance/Automations/drink",
                                  surface: nil, channel: false, assistant: false, now: now)
  let drink = CardFace.of(ChannelBook.Card(id: "c", session: 2, kind: .nudge(actions: ["OK"]), title: "Drink", body: nil, created: now), from: water)
  #expect(drink.mark == .icon(.automations) && drink.open == nil && drink.isInline)
}

@Test func spokenAnswers() {
  let permission = CardFace.of(prompt("Bash", ["command": "ls"], options: [("Yes", nil), ("No", nil)]))
  #expect(permission.heard("allow") == .answer(0) && permission.heard("no") == .answer(1))
  #expect(permission.heard("no, run the unit tests first please") == .text("no, run the unit tests first please"))
  #expect(permission.heard("not sure") == .unclear("I didn't catch that. Say allow or deny."))
  let session = ChannelBook.Session(id: 1, label: "acme", projectDir: nil, surface: "S", channel: true, assistant: false, now: now)
  let nudge = CardFace.of(ChannelBook.Card(id: "b", session: 1, kind: .nudge(actions: ["Open PR", "Not now"]), title: "Done", body: nil, created: now), from: session)
  #expect(nudge.heard("not now") == .answer(1))
  if case .unclear = nudge.heard("what is this about") {} else { Issue.record("Said on a nudge, other words send nothing") }
}
