import Testing
@testable import GlanceCore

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
