import Testing
@testable import GlanceCore

/// The two drawings of a short reply. What doesn't fit gives nil, and the reply shows it as Claude wrote it.
@Suite struct ReplyBlocksTests {
  @Test func aFlowHasNamedRowsOfBoxesAndEnds() {
    let flow = ReplyFlow("Before: Tab A refreshes → Old token dies → Logged out ✗\nNow: Tab A refreshes -> Both stay in ✓\n")
    #expect(flow?.rows.map(\.name) == ["Before", "Now"])
    #expect(flow?.rows[0].boxes == [.init(text: "Tab A refreshes"), .init(text: "Old token dies"), .init(text: "Logged out", end: .bad)])
    #expect(flow?.rows[1].boxes.last == .init(text: "Both stay in", end: .good))
  }

  @Test func aRowNeedsNoNameAndKeepsItsColons() {
    #expect(ReplyFlow("02:30 export runs → 02:30 runs again ✗")?.rows == [.init(name: "", boxes: [.init(text: "02:30 export runs"), .init(text: "02:30 runs again", end: .bad)])])
    #expect(ReplyFlow("Now: localhost:3000 → Too many: wait ✓")?.rows[0] == .init(name: "Now", boxes: [.init(text: "localhost:3000"), .init(text: "Too many: wait", end: .good)]))
  }

  @Test func whatIsNoFlowIsLeftAlone() {
    #expect(ReplyFlow("") == nil && ReplyFlow("just words") == nil && ReplyFlow("A → B\nand a line of prose") == nil && ReplyFlow("A →  → B") == nil)
    #expect(ReplyFlow("a → b → c → d → e → f") == nil && ReplyFlow(Array(repeating: "a → b", count: 5).joined(separator: "\n")) == nil)
  }

  @Test func optionsHaveWhatIsForAndAgainst() {
    let options = ReplyOptions("How should I fix it?\n* Whole cents (my pick)\n+ Always exact\n- Touches 6 files\n* Round at the end\n+ One line\n- Can drift\n")
    #expect(options?.question == "How should I fix it?")
    #expect(options?.choices == [.init(name: "Whole cents", isPick: true, pros: ["Always exact"], cons: ["Touches 6 files"]),
                                 .init(name: "Round at the end", isPick: false, pros: ["One line"], cons: ["Can drift"])])
  }

  @Test func whatIsNoChoiceIsLeftAlone() {
    #expect(ReplyOptions("Fix it?\n* Only one\n+ good") == nil && ReplyOptions("+ good\n* A\n* B") == nil)
    #expect(ReplyOptions("Q?\n* A\n* B\nand a line that is none of these") == nil && ReplyOptions("Q?\nmore\n* A\n* B") == nil)
    #expect(ReplyOptions("Q?\n* A\n* B\n* C\n* D\n* E") == nil)
    #expect(ReplyOptions("* A\n* B")?.question == "")
  }

  @Test func findsTheChoiceInAReply() {
    #expect(ReplyOptions.first(in: "Yes.\n\n```options\nWhich?\n* A\n* B\n```\n")?.choices.count == 2)
    #expect(ReplyOptions.first(in: "Yes.\n\n```swift\n* A\n```") == nil)
  }
}
