import Foundation
import Testing
@testable import GlanceCore

@Suite struct LiveWordsTests {
  @Test func theFirstSentenceShowsOnceMoreFollows() {
    #expect(LiveDraft.ready("") == nil)
    #expect(LiveDraft.ready("Both tabs stay") == nil)
    #expect(LiveDraft.ready("Both tabs stay in.\n\n") == nil)
    #expect(LiveDraft.ready("Both tabs stay in.\n\n```flow\nA") == "Both tabs stay in.\n")
    #expect(LiveDraft.ready("Both tabs stay in.\n\nThe old") == "Both tabs stay in.\n\nThe old")
    let long = String(repeating: "word ", count: 40)
    #expect(LiveDraft.ready(long) == long)
  }

  @Test func anOpenMarkWaits() {
    func tail(_ line: String) -> String? { LiveDraft.ready("Done.\n\n" + line).map { String($0.dropFirst(7)) } }
    #expect(tail("The `refresh") == "The ")
    #expect(tail("The `refresh` and **old") == "The `refresh` and ")
    #expect(tail("See [the page") == "See ")
    #expect(tail("See [the page](https://a.b") == "See ")
    #expect(tail("See [the page](https://a.b) now") == "See [the page](https://a.b) now")
    #expect(tail("-") == "" && tail("```fl") == "" && tail("##") == "")
    #expect(tail("- Plain words") == "- Plain words")
  }

  @Test func aFileShowsWhenItsLineEnds() {
    let line = "- **Film:** `/a/film.mp4` Two minutes"
    for length in 1...line.count { #expect(LiveDraft.ready("Done.\n\n" + line.prefix(length)) == "Done.\n\n", "\(line.prefix(length))") }
    #expect(LiveDraft.ready("Done.\n\n" + line + ".\n") == "Done.\n\n" + line + ".\n")
    #expect(LiveDraft.ready("Done.\n\n- **Tests:** 14 pass") == "Done.\n\n- **Tests:** 14 pass")
  }

  @Test func aDrawingShowsOnceItIsClosedAndCodeAsItIsWritten() {
    #expect(LiveDraft.ready("Done.\n\n```flow\nA → B") == "Done.\n")
    #expect(LiveDraft.ready("Done.\n\n```flow\nA → B\n```\n") == "Done.\n\n```flow\nA → B\n```\n")
    #expect(LiveDraft.ready("Done.\n\n```swift\nlet `a") == "Done.\n\n```swift\nlet `a")
  }

  @Test func aTableShowsFromItsSecondLine() {
    #expect(LiveDraft.ready("Done.\n\n| a | b") == "Done.\n\n")
    #expect(LiveDraft.ready("Done.\n\n| a | b |\n|--") == "Done.\n\n")
    #expect(LiveDraft.ready("Done.\n\n| a | b |\n|---|---|\n| 1") == "Done.\n\n| a | b |\n|---|---|\n")
  }

  /// Whatever is shown stays the start of what is shown next, apart from the end of its last line.
  @Test func whatShowsNeverGoesAway() {
    let reply = "Both tabs stay in.\n\nThe `old` token **lives** on, see [it](https://a.b).\n\n```flow\nA → B ✓\n```\n\n- **Film:** `/a/film.mp4` Two minutes.\n- One more\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nThe end."
    var before = ""
    for length in 1...reply.count {
      guard let now = LiveDraft.ready(String(reply.prefix(length))) else { continue }
      #expect(now.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(before.trimmingCharacters(in: .whitespacesAndNewlines)), "\(now)")
      before = now
    }
    #expect(before == reply)
  }

  @Test func theTranscriptTakesOverOnlyWithTheSameWords() {
    let words = LiveWords(session: "s", step: 1, text: "First.\n\nSecond.\n", done: true)
    #expect(words.landed("Second.") && words.landed("First.\n\nSecond."))
    #expect(!words.landed("First.") && !words.landed(nil) && !words.landed(""))
    let part = LiveWords(session: "s", step: 1, text: "First.\n\nSec", done: false)
    #expect(part.landed("First.\n\nSecond.") && !part.landed("First."))
  }

  @Test func theToolBeingWrittenIsTheRowItWillBe() throws {
    let body = #"{"session":"s","step":2,"text":"Now the test.","done":false,"tool":{"name":"Edit","input":{"file_path":"/p/a/tokens.ts"}}}"#
    let words = try JSONDecoder().decode(LiveWords.self, from: Data(body.utf8))
    guard case .tool("Edit", let kind, nil, false)? = words.tool?.row(root: "/p").kind else { Issue.record("not a tool"); return }
    #expect(kind == .edit(path: "a/tokens.ts", diff: []) || TurnStages.words(kind, name: "Edit") == "Editing tokens.ts")
    #expect(!words.isAnswer)
  }

  // MARK: Files in a reply

  @Test func aFileLineIsReadWithItsNameAndSentence() throws {
    let film = try #require(ReplyFile(line: "- **Launch film:** `/v/film.mp4` 1:41, twelve sessions."))
    #expect(film == ReplyFile(label: "Launch film", path: "/v/film.mp4", note: "Twelve sessions.", kind: .video))
    #expect(ReplyFile(line: "- `~/a b/C.MP3`")?.title == "C.MP3")
    #expect(ReplyFile(line: "* **Report**: `/r.pdf` is ready")?.note == "Ready")
    #expect(ReplyFile(line: "- `docs/a.md` changed") == nil && ReplyFile(line: "- **Tests:** `swift test` passes") == nil && ReplyFile(line: "`/a.mp3`") == nil)
  }

  @Test func filesLeaveTheListAroundThem() {
    let parts = ReplyPart.split("Done.\n\n- **A:** `/a.mp3` First.\n- **B:** `/b.mp3`\n- Plain\n  more")
    #expect(parts.count == 4)
    #expect(parts[3] == .block(Block(kind: .list, markdown: "- Plain\n  more")))
    #expect(parts.map(\.spoken) == ["Done.", "A: First.", "B.", Speech.text(for: Block(kind: .list, markdown: "- Plain\n  more"))])
  }
}
