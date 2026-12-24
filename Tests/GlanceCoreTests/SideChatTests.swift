import Testing
@testable import GlanceCore

/// The side chat (spec 2026-12-24-calm-hyperviz-design.md §C).
@Suite struct SideChatTests {
  @Test func theSessionIsCopiedAndNothingCanChange() throws {
    let all = SideChat.arguments(transcript: "/t/s.jsonl")
    #expect(all.contains("--fork-session") && all.contains("--no-session-persistence") && all.contains("--strict-mcp-config"))
    #expect(all[try #require(all.firstIndex(of: "--resume")) + 1] == "/t/s.jsonl")
    let tools = try #require(all.firstIndex(of: "--tools"))
    #expect(all[(tools + 1)...].prefix { !$0.hasPrefix("--") } == ["Read", "Grep", "Glob"])
    #expect(all.contains(#"{"disableAllHooks":true}"#))
  }

  @Test func anAnswerArrivesInPieces() {
    var talk = SideTalk()
    #expect(talk.ask("  Why?\n") && talk.isBusy && !talk.ask("And?") && talk.turns.map(\.question) == ["Why?"])
    talk.receive(.tool("Reading a.swift…"))
    #expect(talk.turns[0].doing == "Reading a.swift…")
    talk.receive(.text("Because "))
    talk.receive(.text("of the token."))
    #expect(talk.turns[0].answer == "Because of the token." && talk.turns[0].doing == nil && talk.isBusy)
    talk.receive(.done(replacement: nil))
    #expect(!talk.isBusy && !talk.ask(" \n ") && talk.ask("And?"))
  }

  @Test func aFailureEndsTheTurnAndSaysWhy() {
    var talk = SideTalk()
    _ = talk.ask("Why?")
    talk.receive(.failed("Claude Code failed."))
    #expect(!talk.isBusy && talk.turns[0].failure == "Claude Code failed.")
  }

  @Test func aStoppedAnswerKeepsWhatItHas() {
    var talk = SideTalk()
    _ = talk.ask("Why?")
    talk.receive(.text("Because"))
    talk.stop()
    #expect(!talk.isBusy && talk.turns[0].answer == "Because" && talk.turns[0].failure == nil)
    // Late words of the stopped one don't land in it.
    talk.receive(.text(" of"))
    #expect(talk.turns[0].answer == "Because")
  }

  /// In the copy a running command has no result, which reads as a stopped one.
  @Test func itIsToldWhetherTheSessionWorks() {
    #expect(SideChat.note(state: .working).contains("is still running there") && !SideChat.note(state: .waiting).contains("still running"))
    let asks = SideChat.note(state: .prompting)
    #expect(asks.contains("has not run yet") && !asks.contains("still running"))
  }

  /// A new copy of the session knows nothing of what was said beside it.
  @Test func aNewCopyIsToldWhatWasSaid() {
    var talk = SideTalk()
    _ = talk.ask("Why?")
    #expect(talk.message("Why?", state: .waiting) == SideChat.note(state: .waiting) + "\n\nWhy?")
    talk.receive(.text("The token.")); talk.receive(.done(replacement: nil))
    _ = talk.ask("Broken?"); talk.receive(.failed("no"))
    _ = talk.ask("Since when?")
    #expect(talk.message("Since when?", state: .working) == SideChat.note(state: .working) + "\n\nEarlier in this side conversation:\n\nI asked: Why?\nYou answered: The token.\n\nNow I ask: Since when?")
  }
}
