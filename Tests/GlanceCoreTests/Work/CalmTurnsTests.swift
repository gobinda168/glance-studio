import Foundation
import Testing
@testable import GlanceCore

@Suite struct CalmTurnsTests {
  func row(_ id: String, _ kind: TimelineRow.Kind, parent: String? = nil, at: Double? = nil) -> TimelineRow {
    TimelineRow(id: id, kind: kind, time: at.map { Date(timeIntervalSince1970: $0) }, parent: parent)
  }
  func user(_ id: String, at: Double? = nil) -> TimelineRow { row(id, .user(text: id, images: []), at: at) }
  func prose(_ id: String) -> TimelineRow { row(id, .prose(markdown: id)) }
  func tool(_ id: String, _ kind: ToolKind, denied: Bool = false, failed: Bool = false, parent: String? = nil) -> TimelineRow {
    row(id, .tool(name: "T", kind: kind, result: ToolResult(output: "", isError: failed), denied: denied), parent: parent)
  }
  func bash(_ id: String) -> TimelineRow { tool(id, .bash(command: "x", summary: nil)) }
  func edit(_ id: String, _ path: String, denied: Bool = false, failed: Bool = false, parent: String? = nil) -> TimelineRow {
    tool(id, .edit(path: path, diff: []), denied: denied, failed: failed, parent: parent)
  }
  func check(_ id: String, _ name: String, ok: Bool, at: Double, on environment: String? = nil) -> ProofCheckRun {
    ProofCheckRun(id: id, name: name, environment: environment, command: "x", exitCode: ok ? 0 : 1, outputTail: "", at: Date(timeIntervalSince1970: at))
  }
  func page(_ rows: [TimelineRow], ended: Set<String> = [], open: Set<String> = [], earlier: Bool = true, checks: [ProofCheckRun] = []) -> CalmTurns.Page {
    CalmTurns.page(TimelineLayout.blocks(rows), ended: ended, open: open, earlier: earlier, checks: checks)
  }
  /// The items in short: a block by its id, a steps line as "[words]", the earlier questions as "+n".
  func shape(_ page: CalmTurns.Page) -> [String] {
    page.items.map { item in
      switch item { case .block(let block): block.id; case .steps(let steps): "[\(steps.words)]"; case .earlier(let count): "+\(count)" }
    }
  }
  func words(_ rows: [TimelineRow], checks: [ProofCheckRun] = []) -> String {
    shape(page([user("u")] + rows + [prose("z")], checks: checks)).last ?? ""
  }

  // MARK: What shows

  @Test func aTurnIsTheQuestionTheAnswerAndOneLine() {
    #expect(shape(page([user("u"), prose("a"), edit("e", "x.swift"), bash("b"), prose("z")])) == ["u", "z", "[Changed 1 file, ran 1 command]"])
  }

  @Test func anOpenLineShowsEveryStepInOrder() {
    let rows = [user("u"), prose("a"), edit("e", "x.swift"), prose("z"), user("v"), bash("c"), prose("y")]
    let page = page(rows, open: ["u"])
    #expect(shape(page) == ["u", "z", "[Changed 1 file]", "a", "e", "v", "y", "[Ran 1 command]"])
    #expect(Set(page.items.map(\.id)).count == page.items.count)
  }

  @Test func nothingIsHiddenWithoutALine() {
    let rows = [user("u"), prose("a"), prose("z"), user("v"), bash("c"), user("w"), prose("only")]
    #expect(shape(page(rows)) == ["u", "z", "[1 earlier message]", "v", "[Ran 1 command]", "w", "only"])
    #expect(Set(shape(page(rows, open: ["u", "v", "w"]))).isSuperset(of: rows.map(\.id)))
  }

  @Test func onlyTheNewestQuestionShowsUntilTheEarlierAreAskedFor() {
    let rows = [user("u"), prose("a"), user("v"), bash("c"), prose("b"), user("w"), prose("z")]
    #expect(shape(page(rows, ended: ["a", "b"], earlier: false)) == ["+2", "w", "z"])
    #expect(shape(page(rows, ended: ["a", "b"])) == ["u", "a", "v", "b", "[Ran 1 command]", "w", "z"])
    #expect(shape(page([user("u"), prose("a")], ended: ["a"], earlier: false)) == ["u", "a"])
  }

  /// "Also do this", sent while Claude works, doesn't push the first question out of sight.
  @Test func aMessageSentMidTurnKeepsTheQuestionBeforeIt() {
    let page = page([user("t"), prose("a"), user("u"), bash("b"), user("v"), prose("z")], ended: ["a", "z"], earlier: false)
    #expect(shape(page) == ["+1", "u", "[Ran 1 command]", "v", "z"])
    #expect(page.ask == "v" && page.reply == "z")
  }

  /// A background task that finishes wakes Claude with no message of yours: the answer before it stays.
  @Test func anAnswerStaysWhenClaudeIsWokenAfterIt() {
    #expect(shape(page([user("u"), bash("b"), prose("answer"), bash("c"), prose("The build finished")], ended: ["answer", "The build finished"], earlier: false))
            == ["u", "answer", "[Ran 1 command]", "The build finished", "[Ran 1 command]"])
  }

  @Test func compactionInATurnIsAStepAndDoesntEndIt() {
    #expect(shape(page([user("u"), prose("a"), row("k", .compact), bash("b"), prose("z")])) == ["u", "z", "[Ran 1 command]"])
    #expect(shape(page([user("u"), prose("z"), row("k", .compact), row("m", .command(name: "/model", output: nil))], ended: ["z"])) == ["u", "z", "[Context compacted]", "m"])
  }

  @Test func aTranscriptThatStartsMidTurnHasALineToo() {
    let page = page([bash("b"), prose("z")], earlier: false)
    #expect(shape(page) == ["z", "[Ran 1 command]"])
    #expect(page.ask == nil && page.reply == "z")
  }

  // MARK: The line's words

  @Test func theLineCountsWhatAgentsDidAndNotWhatDidntHappen() {
    #expect(words([tool("t", .task(summary: "s")), edit("e", "a.swift", parent: "t"), edit("f", "a.swift"), edit("g", "b.swift", denied: true), edit("h", "c.swift", failed: true)])
            == "[Changed 1 file, used 1 agent]")
  }

  @Test func workWithNothingToCountStillHasWords() {
    #expect(words([tool("r", .read(path: "a.swift")), tool("s", .read(path: "b.swift"))]) == "[Read 2 files]")
    #expect(words([tool("r", .read(path: "a.swift")), tool("s", .web("x"))]) == "[2 steps]")
    #expect(words([tool("s", .other(detail: "x"))]) == "[1 step]")
    #expect(words([edit("g", "b.swift", denied: true)]) == "[1 step]")
  }

  /// A check that failed and then passed has passed; one that ends failed is always said.
  @Test func checksCountOnceByTheirLastRun() {
    let rows = ["1", "2", "3", "4"].map(bash)
    #expect(words(rows, checks: [check("1", "Unit", ok: false, at: 1), check("2", "Unit", ok: true, at: 2), check("3", "E2E", ok: true, at: 3)]) == "[2 checks passed, ran 1 command]")
    #expect(words(rows, checks: [check("1", "Unit", ok: true, at: 1), check("2", "E2E", ok: false, at: 2)]) == "[1 of 2 checks failed, ran 2 commands]")
    #expect(words([bash("1")], checks: [check("1", "Unit", ok: false, at: 1)]) == "[1 check failed]")
    #expect(words([bash("1")], checks: [check("9", "Unit", ok: false, at: 1)]) == "[Ran 1 command]")
  }

  @Test func aCheckThatFailsOnStagingIsntHiddenByOneThatPassesHere() {
    #expect(words([bash("1"), bash("2")], checks: [check("1", "Unit", ok: false, at: 1, on: "staging"), check("2", "Unit", ok: true, at: 2, on: "local")]) == "[1 of 2 checks failed]")
  }

  // MARK: Around the answer

  @Test func picturesAreTheTurnsOwnAndOutcomesFirst() {
    func shot(_ id: String, _ at: Double, _ purpose: ProofCapture.Purpose = .test, _ kind: ProofCapture.Kind = .screenshot) -> ProofCapture {
      ProofCapture(id: id, kind: kind, file: id, caption: "", purpose: purpose, at: Date(timeIntervalSince1970: at), source: .glance)
    }
    let all = [shot("old", 1, .outcome), shot("out", 11, .outcome), shot("a", 12), shot("b", 13), shot("clip", 14, .outcome, .clip)]
    #expect(CalmTurns.pictures(all, since: Date(timeIntervalSince1970: 10)).map(\.id) == ["out", "b"])
    #expect(CalmTurns.pictures(all, since: nil).isEmpty)
    #expect(page([user("u", at: 5), prose("z")]).since == Date(timeIntervalSince1970: 5))
  }

  @Test func aShortFirstParagraphIsTheHeadline() {
    #expect(CalmTurns.hasHeadline(Blocks.split("Two tabs stay signed in.\n\nNot checked on staging.")))
    #expect(CalmTurns.hasHeadline(Blocks.split("Done.")))
    #expect(!CalmTurns.hasHeadline(Blocks.split("# A document\n\nText")))
    #expect(!CalmTurns.hasHeadline(Blocks.split("One line\nand another")) && !CalmTurns.hasHeadline(Blocks.split(String(repeating: "long ", count: 40))))
  }
}
