import Foundation
import Testing
@testable import GlanceCore

/// A made-up home with one Claude project, and what the scan brings from it.
private final class Home {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("memory-home-\(UUID().uuidString)")
  let memory: AgentMemory

  init() throws { memory = try AgentMemory(url: url.appendingPathComponent("memory.sqlite")) }
  deinit { try? FileManager.default.removeItem(at: url) }

  func write(_ path: String, _ text: String) throws {
    let file = url.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }

  func append(_ path: String, _ text: String) throws {
    let handle = try FileHandle(forWritingTo: url.appendingPathComponent(path))
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
  }

  func remove(_ path: String) throws { try FileManager.default.removeItem(at: url.appendingPathComponent(path)) }

  func scan() throws {
    try MemoryScanner.scan(into: memory, journal: url.appendingPathComponent("journal.sqlite"), home: url, temporary: "/tmp/")
  }

  /// What a search for `word` finds, sorted.
  func found(_ word: String) throws -> [String] { try memory.search(word, limit: 25).map(\.item.text).sorted() }
}

private let session = ".claude/projects/-Users-me-app/c1.jsonl"
private let note = ".claude/projects/-Users-me-app/memory/hosting.md"
private let imports = ".codex/external_agent_session_imports.json"

private func claude(_ id: String, _ text: String) -> String {
  JSONValue.object(["type": "user", "uuid": .string(id), "sessionId": "c1", "timestamp": "2026-12-20T10:00:00.000Z",
                    "cwd": "/Users/me/app", "message": ["content": .string(text)]]).text + "\n"
}

private func codex(_ thread: String, _ messages: [(id: String, text: String)], source: JSONValue = "vscode") -> String {
  ([JSONValue.object(["type": "session_meta", "payload": ["id": .string(thread), "cwd": "/Users/me/app", "source": source]])]
    + messages.map { message in
      ["type": "event_msg", "timestamp": "2026-12-20T10:00:00.000Z", "payload": ["type": "item_completed", "item": [
        "type": "UserMessage", "id": .string(message.id), "content": [["type": "text", "text": .string(message.text)]]]]]
    }).map { $0.text + "\n" }.joined()
}

private let copies = #"{"records":[{"imported_thread_id":"t1","source_path":"/Users/me/.claude/projects/-Users-me-app/c1.jsonl","source_modified_at":1795000000000000000}]}"#

@Test func aScanBringsOnlyWhatIsNewAndKeepsWhatIsGone() throws {
  let home = try Home()
  try home.write(session, claude("a", "apple one"))
  try home.write(".claude/projects/-Users-me-app/c1/subagents/agent-x.jsonl", claude("s", "apple of a subagent"))
  try home.write(".codex/sessions/2026/12/20/rollout-1.jsonl", codex("t9", [("m1", "apple in Codex")]))
  try home.write(".codex/archived_sessions/rollout-2.jsonl", codex("t8", [("m2", "apple archived")]))
  try home.write(".codex/sessions/2026/12/20/rollout-3.jsonl", codex("t7", [("m3", "apple of a helper")], source: ["subagent": "review"]))
  try home.scan()
  try home.scan()
  #expect(try home.found("apple") == ["apple archived", "apple in Codex", "apple one"])
  try home.append(session, claude("b", "apple two"))
  try home.scan()
  #expect(try home.found("apple").contains("apple two"))
  try home.remove(session)
  try home.scan()
  #expect(try home.found("apple") == ["apple archived", "apple in Codex", "apple one", "apple two"])
}

@Test func notesAndJournalAreKeptAsTheyAreNow() throws {
  let home = try Home()
  try home.write(note, "---\ndescription: Where the site lives\n---\nbanana on Firebase")
  try home.write(".claude/projects/-Users-me-app/memory/MEMORY.md", "- banana index")
  let journal = try JournalStore(url: home.url.appendingPathComponent("journal.sqlite"))
  let day = try #require(JournalDay(key: "2026-12-20"))
  try journal.save(JournalEntry(id: "e1", day: day, title: "Moved the site", summary: "banana deploy", createdAt: Date()))
  try home.scan()
  #expect(try home.found("banana") == ["banana deploy", "banana on Firebase"])
  // The project folder is gone from this disk: its notes stay under the name Claude Code gave it.
  #expect(try home.memory.projects() == ["-Users-me-app"])
  try home.write(note, "banana on Cloudflare")
  try journal.deleteEntry(id: "e1")
  try home.scan()
  #expect(try home.found("banana") == ["banana on Cloudflare"])
  try home.remove(note)
  try home.scan()
  #expect(try home.found("banana").isEmpty)
}

@Test func aSourceThatCantBeReadKeepsWhatIsThere() throws {
  let home = try Home()
  try home.write(note, "cherry note")
  try home.scan()
  let folder = home.url.appendingPathComponent(".claude/projects/-Users-me-app/memory").path
  try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder)
  defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
  try home.scan()
  #expect(try home.found("cherry") == ["cherry note"])
}

@Test func aCodexCopyIsLeftOutWhileItsClaudeSessionIsKept() throws {
  let home = try Home()
  try home.write(session, claude("a", "damson original"))
  try home.write(imports, copies)
  try home.write(".codex/sessions/2026/12/20/rollout-1.jsonl", codex("t1", [("item-1", "damson original"), ("m1", "damson carried on")]))
  try home.scan()
  #expect(try home.found("damson") == ["damson carried on", "damson original"])
}

@Test func aCodexCopyWhoseOriginalIsGoneIsKeptOnceWithItsDate() throws {
  let home = try Home()
  try home.write(imports, copies)
  let text = codex("t1", [("item-1", "elder first"), ("item-2", "elder second")])
  try home.write(".codex/sessions/2026/12/20/rollout-1.jsonl", text)
  try home.scan()
  // Codex moves the file when the user archives it.
  try home.remove(".codex/sessions/2026/12/20/rollout-1.jsonl")
  try home.write(".codex/archived_sessions/rollout-1.jsonl", text)
  try home.scan()
  let first = try #require(try home.memory.search("first", limit: 5).first)
  #expect(first.item.source == .claude && first.item.session == "c1")
  #expect(first.item.time == Date(timeIntervalSince1970: 1_795_000_000))
  #expect(try home.memory.around(first, count: 3).after.map(\.item.text) == ["elder second"])
  #expect(try home.found("elder") == ["elder first", "elder second"])
}

private let zstd = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd"]
  .first(where: FileManager.default.isExecutableFile)

@Test(.enabled(if: zstd != nil, "needs Homebrew's zstd")) func aCompressedCodexSessionIsReadOnce() throws {
  let home = try Home()
  let file = ".codex/sessions/2026/12/20/rollout-1.jsonl"
  try home.write(file, codex("t9", [("m1", "fig one"), ("m2", "fig two")]))
  try home.scan()
  _ = GitHubCLI.execute(try #require(zstd), ["-q", "--rm", home.url.appendingPathComponent(file).path])
  #expect(MemoryScanner.codexFiles(in: home.url.appendingPathComponent(".codex")).map(\.lastPathComponent) == ["rollout-1.jsonl.zst"])
  try home.scan()
  #expect(try home.found("fig") == ["fig one", "fig two"])
  // A compressed one it never saw before.
  let fresh = try Home()
  try FileManager.default.createDirectory(at: fresh.url.appendingPathComponent(".codex"), withIntermediateDirectories: true)
  try FileManager.default.copyItem(at: home.url.appendingPathComponent(".codex/sessions"), to: fresh.url.appendingPathComponent(".codex/sessions"))
  try fresh.scan()
  #expect(try fresh.found("fig") == ["fig one", "fig two"])
}
