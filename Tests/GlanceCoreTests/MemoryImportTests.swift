import Foundation
import Testing
@testable import GlanceCore

private func claude(_ content: JSONValue, _ extra: [String: JSONValue] = [:], model: JSONValue = .null) -> MemoryItem? {
  let line = JSONValue.object([
    "type": "user", "uuid": "u1", "sessionId": "s1", "timestamp": "2026-12-20T10:00:00.000Z", "cwd": "/Users/me/app",
    "message": ["content": content, "model": model],
  ].merging(extra) { $1 }).text
  return MemoryImport.claude(line: line, project: { $0 }, temporary: "/tmp/")
}

private let time = Date(timeIntervalSince1970: 1_797_760_800) // 2026-12-20 10:00 UTC

@Test func whatTheUserAndClaudeWroteIsKept() {
  #expect(claude("Why does it flicker?") == MemoryItem(source: .claude, externalID: "u1", role: .user, agent: "Claude",
    project: "/Users/me/app", session: "s1", time: time, text: "Why does it flicker?"))
  let reply = claude([["type": "thinking", "thinking": "hm"], ["type": "text", "text": "The window fades."],
                      ["type": "tool_use", "name": "Bash", "input": ["command": "ls"]], ["type": "text", "text": "Fixed."]],
                     ["type": "assistant"])
  #expect(reply?.role == .assistant)
  #expect(reply?.text == "The window fades.\n\nFixed.")
  #expect(claude("What we did so far", ["isCompactSummary": true])?.role == .summary)
  #expect(claude("typed", ["origin": ["kind": "human"]]) != nil)
}

@Test func whatTheUserTypedWhileClaudeWorkedIsKept() {
  func queued(_ extra: [String: JSONValue]) -> MemoryItem? {
    claude(.null, ["type": "attachment", "attachment": .object(["type": "queued_command", "commandMode": "prompt",
                                                              "prompt": "and the left edge"].merging(extra) { $1 })])
  }
  #expect(queued([:])?.text == "and the left edge")
  #expect(queued(["origin": ["kind": "human"], "prompt": [["type": "text", "text": "see this"], ["type": "image"]]])?.role == .user)
  #expect(queued(["origin": ["kind": "peer"]]) == nil)
  #expect(queued(["commandMode": "task-notification"]) == nil)
  #expect(claude(.null, ["type": "attachment", "attachment": ["type": "file", "content": "x"]]) == nil)
}

@Test func theAnswersPickedInAQuestionCardAreTheUsers() {
  let answers = claude([["type": "tool_result", "content": "User has answered"]], ["toolUseResult": [
    "questions": [["question": "Which licence?"]], "answers": ["Which licence?": "GPL-3.0", "Ship it?": "Yes"]]])
  #expect(answers?.role == .user)
  #expect(answers?.text == "Ship it?\nAnswer: Yes\nWhich licence?\nAnswer: GPL-3.0")
}

@Test func whatToolsWroteIsLeftOut() {
  #expect(claude("Base directory for this skill", ["isMeta": true]) == nil)
  #expect(claude("a subagent's prompt", ["isSidechain": true]) == nil)
  #expect(claude("API Error: 500", ["type": "assistant", "isApiErrorMessage": true]) == nil)
  #expect(claude("No response requested.", ["type": "assistant"], model: "<synthetic>") == nil)
  #expect(claude("[auto-continue]", ["origin": ["kind": "task-notification"]]) == nil)
  #expect(claude("in a temp folder", ["cwd": "/tmp/x"]) == nil)
  #expect(claude([["type": "tool_result", "content": "secret file"], ["type": "text", "text": "x"]]) == nil)
  #expect(claude([["type": "image", "source": [:]]]) == nil)
  #expect(claude("a title", ["type": "ai-title"]) == nil)
  for text in ["<command-name>/clear</command-name>", "<bash-input>ls</bash-input>", "[Request interrupted by user]",
               "<local-command-stdout>ok</local-command-stdout>", "<system-reminder>never closed", "  "] {
    #expect(claude(.string(text)) == nil, "\(text)")
  }
}

@Test func hiddenRemindersGoAndTheRestOfTheMessageStays() {
  #expect(claude("<system-reminder>\nuse the\nskill</system-reminder>\nfix the orb<system-reminder>x</system-reminder>")?.text == "fix the orb")
  #expect(claude("<pasted_content id=\"1\">log</pasted_content> what is this?")?.text.hasPrefix("<pasted_content") == true)
}

@Test func secretsAreMaskedAndAPastedLogIsCut() {
  #expect(claude("DB_PASSWORD=hunter2 fails")?.text == "DB_PASSWORD=‹redacted› fails")
  let long = claude(.string(String(repeating: "a", count: 100_050)))?.text
  #expect(long?.hasSuffix("a\n[cut: 100050 characters in all]") == true)
}

@Test func aLineThatDoesntFitIsSkipped() {
  for line in ["", "not json", "[]", #"{"type":"user"}"#, #"{"type":"user","uuid":"u","sessionId":"s","cwd":"/a","message":"x"}"#] {
    #expect(MemoryImport.claude(line: line, project: { $0 }) == nil)
  }
}

// MARK: Codex

private func meta(source: JSONValue = "vscode", cwd: JSONValue = "/Users/me/app") -> String {
  JSONValue.object(["type": "session_meta", "timestamp": "2026-12-20T10:00:00.000Z",
                    "payload": ["id": "t1", "cwd": cwd, "source": source]]).text
}

private func codex(_ text: String, type: JSONValue = "UserMessage", id: JSONValue = "msg_1", isCopy: Bool = false,
                   original: MemoryImport.Original? = nil) -> MemoryItem? {
  let line = JSONValue.object(["type": "event_msg", "timestamp": "2026-12-20T10:00:00.000Z", "payload": [
    "type": "item_completed", "thread_id": "t1", "item": ["type": type, "id": id, "content": [
      ["type": type == "AgentMessage" ? "Text" : "text", "text": .string(text)], ["type": "local_image", "path": "/x.png"]]]]]).text
  return MemoryImport.codex(line: line, session: .init(id: "t1", folder: "/Users/me/app"), isCopy: isCopy,
                            original: original, project: "/Users/me/app")
}

@Test func aCodexFilesFirstLineSaysWhoseSessionItIs() {
  #expect(MemoryImport.codexSession(line: meta(), temporary: "/tmp/") == .init(id: "t1", folder: "/Users/me/app"))
  #expect(MemoryImport.codexSession(line: meta(source: ["subagent": ["thread_spawn": [:]]]), temporary: "/tmp/") == nil)
  #expect(MemoryImport.codexSession(line: meta(cwd: "/tmp/x"), temporary: "/tmp/") == nil)
  #expect(MemoryImport.codexSession(line: "{}", temporary: "/tmp/") == nil)
}

@Test func whatTheUserAndCodexWroteIsKept() {
  #expect(codex("Rename the pet") == MemoryItem(source: .codex, externalID: "t1:msg_1", role: .user, agent: "Codex",
    project: "/Users/me/app", session: "t1", time: time, text: "Rename the pet"))
  #expect(codex("Done.", type: "AgentMessage")?.role == .assistant)
  // An older Codex numbered its own messages too.
  #expect(codex("Hello", id: "item-3")?.externalID == "t1:item-3")
  #expect(codex("ls", type: "CommandExecution") == nil)
  #expect(MemoryImport.codex(line: #"{"type":"response_item","payload":{"type":"message","role":"user"}}"#,
                             session: .init(id: "t1", folder: "/"), isCopy: false, original: nil, project: nil) == nil)
}

@Test func aCopiedMessageIsKeptOnlyWithoutItsOriginalAndWithItsDate() {
  let original = MemoryImport.Original(session: "c1", changed: Date(timeIntervalSince1970: 500))
  #expect(codex("from Claude", id: "item-3", isCopy: true) == nil)
  #expect(codex("from Claude", type: "AgentMessage", id: "item-3", isCopy: true, original: original)
    == MemoryItem(source: .claude, externalID: "t1:item-3", role: .assistant, agent: "Claude", project: "/Users/me/app",
                  session: "c1", time: Date(timeIntervalSince1970: 500), text: "from Claude"))
  // Codex's own line at the end of a copy.
  #expect(codex("<EXTERNAL SESSION IMPORTED>", type: "AgentMessage", id: "item-4", isCopy: true, original: original) == nil)
  // What was said in Codex after the copy is Codex's.
  #expect(codex("carried on in Codex", isCopy: true)?.source == .codex)
}

@Test func codexsListOfCopiesNamesTheClaudeSessionAndItsDate() {
  let list = #"{"records":[{"imported_thread_id":"t1","source_path":"/Users/me/.claude/projects/-Users-me-app/c1.jsonl","source_modified_at":1797159364193474938},{"imported_thread_id":"t2"}]}"#
  let originals = MemoryImport.originals(Data(list.utf8))
  #expect(originals.keys.sorted() == ["t1"])
  #expect(originals["t1"]?.session == "c1")
  #expect(Int(originals["t1"]?.changed.timeIntervalSince1970 ?? 0) == 1_797_159_364)
  #expect(MemoryImport.originals(Data("oops".utf8)).isEmpty)
}

// MARK: Notes and Journal

@Test func aNotesTitleIsItsDescription() {
  let file = URL(fileURLWithPath: "/m/hosting-choice.md")
  let note = MemoryImport.note("---\nname: hosting\ndescription: \"Hosting is Firebase\"\n---\n\nBecause of the domain.\n",
                               file: file, changed: time, project: "/Users/me/app")
  #expect(note == MemoryItem(source: .note, externalID: "/m/hosting-choice.md", agent: "Claude", project: "/Users/me/app",
                             time: time, title: "Hosting is Firebase", text: "Because of the domain."))
  #expect(MemoryImport.note("---\nname: hosting\n---\nx", file: file, changed: time, project: nil).title == "hosting")
  #expect(MemoryImport.note("just text", file: file, changed: time, project: nil).title == "hosting-choice")
}

@Test func aJournalEntryKeepsItsProblemAndLesson() throws {
  let day = try #require(JournalDay(key: "2026-12-20"))
  let entry = JournalEntry(id: "e1", day: day, title: "Fixed the flicker", summary: "Tabs no longer fade.",
                           challenge: "It only showed in full screen.", lesson: "Test in full screen.",
                           skills: ["swiftui", "debugging"], createdAt: time)
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kolkata"))
  let item = MemoryImport.journal(entry, calendar: calendar, project: "/Users/me/app")
  #expect(item.title == "Fixed the flicker")
  #expect(item.text == "Tabs no longer fade.\nChallenge: It only showed in full screen.\nLesson: Test in full screen.\nSkills: swiftui, debugging")
  #expect(JournalDay(item.time, calendar: calendar) == day)
}
