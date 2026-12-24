import Foundation
import Testing
@testable import GlanceCore

/// What Claude proposed in a transcript: the Claude app's cards, and the `suggest` block of the short style.
@Suite struct TaskSuggestionTests {
  func json(_ value: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)! }
  func assistant(_ content: [[String: Any]], uuid: String = "m1") -> String {
    json(["type": "assistant", "uuid": uuid, "sessionId": "s1", "timestamp": "2026-12-24T10:00:00.000Z", "message": ["role": "assistant", "content": content]])
  }
  func proposes(_ id: String, title: String = "End the other tabs too", background: String? = "Only one tab ends.") -> String {
    var input: [String: Any] = ["title": title, "prompt": "Fix logout in src/auth", "initiation": "suggested"]
    input["background"] = background
    return assistant([["type": "tool_use", "id": id, "name": "mcp__ccd_session__start_session", "input": input]])
  }
  func result(_ id: String, _ text: String, asList: Bool = true) -> String {
    json(["type": "user", "sessionId": "s1", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": asList ? [["type": "text", "text": text]] as Any : text]]]])
  }
  let proposed = #"Proposed "End the other tabs too" (task_id: task_ab12cd34). The user sees a card and nothing runs until they start it"#
  func scan(_ lines: [String]) -> SuggestionScan { var scan = SuggestionScan(session: "s1", project: "/p/acme"); lines.forEach { scan.ingest(Data($0.utf8)) }; return scan }

  @Test func aProposedCardIsASuggestion() {
    for asList in [true, false] {
      #expect(scan([proposes("t1"), result("t1", proposed, asList: asList)]).found == [
        TaskSuggestion(id: "task_ab12cd34", title: "End the other tabs too", why: "Only one tab ends.", prompt: "Fix logout in src/auth", session: "s1", project: "/p/acme",
                   at: Date(timeIntervalSince1970: 1_798_106_400))])
    }
  }

  @Test func oneNotProposedOrTakenBackIsNone() {
    #expect(scan([proposes("t1")]).found.isEmpty)
    #expect(scan([proposes("t1"), result("t1", "The user chose \"New session\" and it started")]).found.isEmpty)
    #expect(scan([proposes("t1"), result("t2", proposed)]).found.isEmpty)
    let back = assistant([["type": "tool_use", "id": "t3", "name": "mcp__ccd_session__dismiss_task", "input": ["task_id": "task_ab12cd34"]]])
    let taken = scan([proposes("t1"), result("t1", proposed), back])
    #expect(taken.found.isEmpty && taken.withdrawn == ["task_ab12cd34"])
  }

  /// A file is read on from where it was, which can be between a call and its result.
  @Test func anOpenCallIsKnown() {
    var scan = scan([proposes("t1")])
    #expect(scan.isWaiting)
    scan.ingest(Data(result("t1", proposed).utf8))
    #expect(!scan.isWaiting && scan.found.count == 1)
  }

  @Test func theBlockOfAShortReplyHasOneALine() {
    let text = "Fixed.\n\n```suggest\nInvoice emails round differently: The email adds up the lines again.\n\nPage the billing list\n```\n"
    let found = scan([assistant([["type": "text", "text": text]], uuid: "m7")]).found
    #expect(found.map(\.id) == ["m7-0", "m7-1"])
    #expect(found.map(\.title) == ["Invoice emails round differently", "Page the billing list"] && found.map(\.why) == ["The email adds up the lines again.", ""])
    #expect(found[0].prompt == "")
  }

  @Test func subagentsAndBrokenLinesSayNothing() {
    let side = json(["type": "assistant", "uuid": "x", "isSidechain": true, "message": ["content": [["type": "text", "text": "```suggest\nA: b\n```"]]]])
    #expect(scan([side, "{", "", "null"]).found.isEmpty)
  }

  // MARK: The list

  func one(_ id: String, _ title: String = "T", session: String = "s1", at: Double = 0) -> TaskSuggestion {
    TaskSuggestion(id: id, title: title, why: "", prompt: "", session: session, project: nil, at: Date(timeIntervalSince1970: at))
  }

  @Test func whatWasDismissedOrStartedNeverComesBack() {
    var list = TaskSuggestionList()
    list.add([one("a"), one("b", "U")])
    list.remove("a")
    list.add([one("a"), one("b", "U")])
    #expect(list.items.map(\.id) == ["b"])
    // Said again in other words' id, but the same work of the same session.
    list.add([one("c", "t")])
    #expect(list.items.map(\.id) == ["b"])
    list.restore(one("a"))
    #expect(Set(list.items.map(\.id)) == ["a", "b"])
  }

  @Test func theSameWorkFromAnotherSessionIsItsOwn() {
    var list = TaskSuggestionList()
    list.add([one("a", at: 1), one("b", session: "s2", at: 2)])
    #expect(list.items.map(\.id) == ["b", "a"])
  }

  /// The point of keeping them: the app drops a card after a week, here it stays.
  @Test func anExpiredOneStaysAndAStartedOneGoes() {
    var list = TaskSuggestionList()
    list.add([one("a", "A"), one("b", "B"), one("c", "C")])
    list.settle(["a": "started_notified", "b": "expired", "c": "dismissed"])
    #expect(list.items.map(\.id) == ["b"])
  }

  @Test func theListSurvivesARoundTrip() throws {
    var list = TaskSuggestionList(); list.add([one("a"), one("b", "U")]); list.remove("a")
    #expect(try JSONDecoder().decode(TaskSuggestionList.self, from: JSONEncoder().encode(list)) == list)
  }
}
