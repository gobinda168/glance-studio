import Foundation
import Testing
@testable import GlanceCore

// Screens recorded from Claude Code 2.1.292 at 100 columns while it wrote a reply.
private func fixture(_ name: String) throws -> String {
  let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Fixtures/live-reply/\(name).txt")
  return try String(contentsOf: url, encoding: .utf8)
}

@Test func aReplyBeingWrittenIsReadOffTheScreen() throws {
  let screen = try #require(LiveReply.parse(screen: try fixture("writing")))
  #expect(screen.startSeen)
  #expect(screen.width == 100)
  #expect(screen.lines.first == "How River Deltas Form")
  #expect(screen.lines.last?.hasPrefix("layers, progressively building new land.") == true)
}

@Test func wrappedLinesJoinAgainAndTheRestKeepTheirLines() throws {
  let screen = try #require(LiveReply.parse(screen: try fixture("writing")))
  let text = LiveReply.text(screen.lines, width: screen.width)
  #expect(text.contains("when water velocity decreases at the mouth"))
  #expect(text.contains("creating a fan-like pattern\n• Gradual expansion"))
  #expect(text.contains("class Delta:\n    def __init__(self, sediment=1000):"))
  #expect(text.contains("its current slows dramatically. This velocity drop causes"))
  #expect(text.contains("characteristic delta structure.\n\nOver decades"))
}

@Test func nothingShowsWhileClaudeThinksOrRunsATool() throws {
  #expect(LiveReply.parse(screen: try fixture("thinking")) == nil)
  #expect(LiveReply.parse(screen: try fixture("tool")) == nil)
}

@Test func aScreenWithoutTheInputBoxIsNotRead() {
  #expect(LiveReply.parse(screen: "⏺ Some words\n  more words\n") == nil)
}

@Test func aLongReplyKeepsItsStartOnceItScrollsOff() throws {
  let first = try #require(LiveReply.parse(screen: try fixture("writing")))
  let later = try #require(LiveReply.parse(screen: try fixture("scrolled")))
  #expect(!later.startSeen)
  let merged = LiveReply.merge(first.lines, later)
  #expect(merged.first == "How River Deltas Form")
  #expect(merged.count == first.lines.count)
  // With nothing kept, the screen alone is what's known.
  #expect(LiveReply.merge([], later) == later.lines)
}

@Test func theTranscriptsCopyReplacesThePreview() {
  let preview = "How River Deltas Form\n\n• Sediment deposition: Rivers carry sediment downstream and deposit it"
  let written = "## How River Deltas Form\n\n- **Sediment deposition**: Rivers carry sediment downstream and deposit it when…"
  #expect(LiveReply.landed(preview, prose: written))
  #expect(!LiveReply.landed(preview, prose: "Something else entirely"))
  #expect(!LiveReply.landed(preview, prose: nil))
}

@Test func theQuestionsAReplyEndsWithAreFound() {
  let reply = """
  The 90-day limit is gone. Why did it matter? It hid the old cases.

  The draft asks Rob to check with Mining.

  Should I send it to your self-DM first, or will you post it? Also: want me to measure **bge-m3** next?
  """
  #expect(ReplyQuestions.find(in: reply) == [
    "Should I send it to your self-DM first, or will you post it?",
    "Also: want me to measure bge-m3 next?",
  ])
}

@Test func questionsInCodeOrListsAreHandled() {
  let reply = """
  Done.

  ```swift
  let ok = x ? a : b // is this right?
  ```

  1. Do you want the old flag removed?
  2. Should the tests run on CI too?
  """
  #expect(ReplyQuestions.find(in: reply) == ["Do you want the old flag removed?", "Should the tests run on CI too?"])
  #expect(ReplyQuestions.find(in: "All done, the build passes.").isEmpty)
}
