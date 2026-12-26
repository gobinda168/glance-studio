import Testing
@testable import GlanceCore

// MARK: Tables

@Test func readsATablesCellsAndSides() {
  let table = MarkdownTable("""
  | Service | Status | Cost |
  |---|:---:|---:|
  | `api` | **Down** | 12 |
  | web | OK | 3 |
  """)
  #expect(table?.header == ["Service", "Status", "Cost"])
  #expect(table?.sides == [.leading, .center, .trailing])
  #expect(table?.rows == [["`api`", "**Down**", "12"], ["web", "OK", "3"]])
}

@Test func aTablesPipesBreaksAndRaggedRows() {
  let table = MarkdownTable("| a | b |\n|---|---|\n| `x \\| y` | one<br>two |\n| short |\n| 1 | 2 | 3 |\n| | 2 |")
  #expect(table?.rows == [["`x | y`", "one\ntwo"], ["short", ""], ["1", "2"], ["", "2"]])
}

@Test func linesWithoutTheRuleRowAreNoTable() {
  #expect(MarkdownTable("| a | b |") == nil)
  #expect(MarkdownTable("| a | b |\n| 1 | 2 |") == nil)
  // Still being written.
  #expect(MarkdownTable("| a | b |\n|---") == nil)
}

// MARK: Lists

@Test func readsAListsItems() {
  let items = MarkdownList.items("- one\n  goes on\n  1. two\n- [x] done\n- [ ] not yet")
  #expect(items.map(\.text) == ["one goes on", "two", "done", "not yet"])
  #expect(items.map(\.marker) == ["•", "1.", "•", "•"])
  #expect(items.map(\.depth) == [0, 1, 0, 0])
  #expect(items.map(\.done) == [nil, nil, true, false])
  #expect(items.allSatisfy { $0.rest.isEmpty })
}

@Test func codeInsideAnItemKeepsItsLines() {
  let md = "1. Run this:\n   ```bash\n   npm ci\n\n   npm test\n     --watch\n   ```\n2. Then look"
  let blocks = Blocks.split(md)
  #expect(blocks.map(\.kind) == [.list])
  let items = MarkdownList.items(blocks[0].markdown)
  #expect(items.map(\.text) == ["Run this:", "Then look"])
  #expect(items[0].rest == "```bash\nnpm ci\n\nnpm test\n  --watch\n```")
}

@Test func aListInsideTheCodeOfAnItemIsCode() {
  let items = MarkdownList.items("- Write:\n  ```yaml\n  - a\n  - b\n  ```\n- next")
  #expect(items.map(\.text) == ["Write:", "next"])
  #expect(items[0].rest == "```yaml\n- a\n- b\n```")
}

@Test func anItemsSecondParagraphStaysWithIt() {
  let blocks = Blocks.split("1. First.\n\n   More on it.\n\n2. Second.\n\nAfter.")
  #expect(blocks.map(\.kind) == [.list, .paragraph])
  let items = MarkdownList.items(blocks[0].markdown)
  #expect(items.map(\.text) == ["First.", "Second."])
  #expect(items[0].rest == "More on it.")
}

@Test func codeAfterAListIsItsOwnBlock() {
  #expect(Blocks.split("- one\n\n```sh\nls\n```\n\nEnd").map(\.kind) == [.list, .code, .paragraph])
  #expect(Blocks.split("- one\n```sh\nls\n```\nEnd").map(\.kind) == [.list, .code, .paragraph])
}
