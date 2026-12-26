import Foundation
import Testing
@testable import GlanceCore

private func withStore(_ body: (AgentMemory, URL) throws -> Void) throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  let url = folder.appendingPathComponent("memory.sqlite")
  try body(try AgentMemory(url: url), url)
}

private func message(_ id: String, _ text: String, at seconds: Double = 0, session: String = "s1",
                     project: String = "/code/app", role: MemoryItem.Role = .assistant) -> MemoryItem {
  MemoryItem(source: .claude, externalID: id, role: role, agent: "Claude", project: project, session: session,
             time: Date(timeIntervalSince1970: seconds), text: text)
}

private func note(_ id: String, _ text: String, title: String = "") -> MemoryItem {
  MemoryItem(source: .note, externalID: id, agent: "Claude", project: "/code/app", time: Date(timeIntervalSince1970: 0),
             title: title, text: text)
}

private let mark = UsageStore.FileMark(offset: 10, inode: 7, size: 12)

@Test func aMessageIsKeptOnceAndItsFilesMarkIsRemembered() throws {
  try withStore { store, url in
    try store.add([message("a", "Studio crashed on launch")], path: "/t/a.jsonl", mark: mark)
    try store.add([message("a", "changed"), message("b", "Fixed it")], path: "/t/b.jsonl", mark: mark)
    #expect(try store.search("crashed", limit: 10).map(\.item.text) == ["Studio crashed on launch"])
    #expect(try store.search("changed", limit: 10).isEmpty)
    #expect(try store.marks() == ["/t/a.jsonl": mark, "/t/b.jsonl": mark])
    #expect(try store.hasClaudeSession("s1") && !store.hasClaudeSession("s2"))
    // Another process sees it.
    #expect(try AgentMemory(url: url).search("fixed", limit: 10).count == 1)
  }
}

@Test func mirroringAddsChangesAndRemovesAndTheSearchFollows() throws {
  try withStore { store, _ in
    try store.mirror([note("/m/a.md", "hosting is Firebase"), note("/m/b.md", "the voice is Devesh")], from: .note)
    let id = try #require(try store.search("firebase", limit: 10).first?.id)
    try store.mirror([note("/m/a.md", "hosting is Cloudflare")], from: .note)
    #expect(try store.search("firebase", limit: 10).isEmpty)
    #expect(try store.search("devesh", limit: 10).isEmpty)
    #expect(try store.search("cloudflare", limit: 10).map(\.id) == [id])
  }
}

@Test func mirroringOneSourceLeavesTheOthers() throws {
  try withStore { store, _ in
    try store.add([message("a", "a message about hosting")], path: "/t", mark: mark)
    _ = try store.remember("hosting stays on Firebase", agent: "Codex", project: nil)
    try store.mirror([], from: .note)
    #expect(try store.search("hosting", limit: 10).count == 2)
  }
}

@Test func wordsMatchInAnyFormAndAnyOfThemIsEnough() throws {
  try withStore { store, _ in
    try store.add([message("a", "Terminals opened in a new Space"), message("b", "The splits resize")], path: "/t", mark: mark)
    #expect(try store.search("terminal opening", limit: 10).map(\.item.externalID) == ["a"])
    #expect(try store.search("why does the split misbehave", limit: 10).first?.item.externalID == "b")
  }
}

@Test func anythingCanBeTypedIntoASearch() throws {
  try withStore { store, _ in
    try store.add([message("a", "C++ says NOT FOUND, see \"foo\" (bar) *"), message("b", "जय श्री राम lettering")],
                  path: "/t", mark: mark)
    for query in ["\"foo", "foo\" OR", "NOT", "bar) AND (", "*", "C++", "text:foo", "foo - bar", "NEAR(foo bar)", "^foo", ""] {
      _ = try store.search(query, limit: 5)
    }
    #expect(try store.search("\"foo", limit: 5).map(\.item.externalID) == ["a"])
    #expect(try store.search("राम", limit: 5).map(\.item.externalID) == ["b"])
    #expect(try store.search("* - ()", limit: 5).isEmpty)
  }
}

@Test func notesComeFirstAndMessagesKeepHalfThePlaces() throws {
  try withStore { store, _ in
    try store.mirror((0..<8).map { note("/m/\($0).md", "flicker note \($0)") }, from: .note)
    try store.add((0..<8).map { message("m\($0)", "flicker message \($0)") }, path: "/t", mark: mark)
    #expect(try store.search("flicker", limit: 10).map(\.item.source)
      == Array(repeating: .note, count: 5) + Array(repeating: .claude, count: 5))
    #expect(try store.search("flicker", limit: 1).map(\.item.source) == [.note])
    // A side with fewer matches leaves its places to the other.
    #expect(try store.search("note", limit: 10).count == 8)
    try store.mirror([note("/m/0.md", "flicker note")], from: .note)
    #expect(try store.search("flicker", limit: 8).map(\.item.source) == [.note] + Array(repeating: .claude, count: 7))
  }
}

@Test func aSearchCanStayInSomeProjectsAndShowsTheWordsAroundTheMatch() throws {
  try withStore { store, _ in
    let long = String(repeating: "filler ", count: 300)
    try store.add([message("a", long + "the needle is here " + long), message("b", "needle", project: "/code/other")],
                  path: "/t", mark: mark)
    #expect(try store.search("needle", in: ["/code/other"], limit: 10).map(\.item.externalID) == ["b"])
    #expect(try store.search("needle", in: [], limit: 10).isEmpty)
    let text = try #require(try store.search("needle", in: ["/code/app"], limit: 10).first?.item.text)
    #expect(text.contains("the needle is here") && text.count < 500)
    #expect(try store.projects() == ["/code/app", "/code/other"])
  }
}

@Test func aMessageIsReadWithTheOnesAroundIt() throws {
  try withStore { store, _ in
    // b and c were written in the same moment: they keep the order they came in.
    try store.add([message("a", "one", at: 1), message("b", "two", at: 2), message("c", "three", at: 2),
                   message("d", "four", at: 3), message("x", "elsewhere", at: 2, session: "s2")], path: "/t", mark: mark)
    let three = try #require(try store.search("three", limit: 1).first)
    let around = try store.around(three, count: 2)
    #expect(around.before.map(\.item.text) == ["one", "two"])
    #expect(around.after.map(\.item.text) == ["four"])
    #expect(try store.item(three.id)?.item.text == "three")
    #expect(try store.item(999) == nil)
  }
}

@Test func aFactIsSavedOnceAndCanReplaceAnother() throws {
  try withStore { store, _ in
    let first = try store.remember("deploys go to Sydney", agent: "Claude", project: "/code/app")
    #expect(try store.remember("deploys go to Sydney", agent: "Codex", project: "/code/app") == first)
    let second = try store.remember("deploys go to Mumbai", agent: "Codex", project: "/code/app", replacing: first)
    #expect(try store.search("deploys", limit: 10).map(\.id) == [second])
    #expect(try store.item(first) == nil)
    // Saying it again, "replacing" itself, keeps it.
    #expect(try store.remember("deploys go to Mumbai", agent: "Codex", project: "/code/app", replacing: second) == second)
    #expect(try store.item(second)?.item.agent == "Codex")
  }
}

@Test func onlyAFactCanBeReplaced() throws {
  try withStore { store, _ in
    try store.add([message("a", "a message")], path: "/t", mark: mark)
    let id = try #require(try store.search("message", limit: 1).first?.id)
    _ = try store.remember("a fact", agent: "Codex", project: nil, replacing: id)
    #expect(try store.item(id) != nil)
  }
}

/// Another process writing to the store at `url` for `seconds`; returns once it holds the file.
private func writeElsewhere(_ url: URL, for seconds: TimeInterval) {
  let holding = DispatchSemaphore(value: 0)
  Thread.detachNewThread {
    let other = try? SQLiteDatabase(url: url, name: "memory")
    try? other?.exec("BEGIN IMMEDIATE")
    holding.signal()
    Thread.sleep(forTimeInterval: seconds)
    try? other?.exec("COMMIT")
  }
  holding.wait()
}

@Test func aSaveWaitsForAnotherProcesssWrite() throws {
  try withStore { store, url in
    writeElsewhere(url, for: 0.3)
    _ = try store.remember("saved while the helper was writing", agent: "Codex", project: nil)
    #expect(try store.search("helper", limit: 5).count == 1)
  }
}

@Test func aSearchDoesntWaitForAnotherProcesssWrite() throws {
  try withStore { store, url in
    _ = try store.remember("found during a long import", agent: "Codex", project: nil)
    writeElsewhere(url, for: 1)
    let start = Date()
    #expect(try AgentMemory(url: url).search("import", limit: 5).count == 1)
    #expect(Date().timeIntervalSince(start) < 0.5)
  }
}

@Test func memoryIsOffUntilItIsTurnedOn() throws {
  try withStore { store, url in
    #expect(try !store.isOn())
    try store.setOn(true)
    #expect(try AgentMemory(url: url).isOn())
    try store.setOn(false)
    #expect(try !AgentMemory(url: url).isOn())
  }
}

@Test func onlyTheUserCanReadTheFiles() throws {
  try withStore { store, url in
    try store.add([message("a", "private")], path: "/t", mark: mark)
    for suffix in ["", "-wal", "-shm"] {
      let mode = try FileManager.default.attributesOfItem(atPath: url.path + suffix)[.posixPermissions] as? Int
      #expect(mode == 0o600, "memory.sqlite\(suffix)")
    }
  }
}

@Test func aDamagedMemoryIsMovedAsideAndANewerOrBusyOneLeftAlone() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memory-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let url = folder.appendingPathComponent("memory.sqlite")
  try Data(repeating: 0x41, count: 4096).write(to: url)
  let opened = try AgentMemory.open(url: url, now: Date(timeIntervalSince1970: 1234))
  #expect(opened.movedAside?.lastPathComponent == "memory-damaged-1234.sqlite")
  #expect(try opened.store.projects().isEmpty)

  let newer = folder.appendingPathComponent("newer.sqlite")
  _ = try AgentMemory(url: newer)
  try SQLiteDatabase(url: newer, name: "memory").run("UPDATE meta SET value = '99' WHERE key = 'schema'", [])
  #expect(throws: AgentMemory.NewerSchema.self) { _ = try AgentMemory.open(url: newer) }

  struct Never: Error {}
  let busy = folder.appendingPathComponent("busy.sqlite")
  _ = try AgentMemory(url: busy)
  #expect(throws: SQLiteFailure.self) {
    _ = try SQLiteDatabase.openOrReplace(busy, unless: Never.self, now: Date()) { _ -> Int in
      throw SQLiteFailure(description: "locked", isBusy: true)
    }
  }
  #expect(FileManager.default.fileExists(atPath: busy.path))
}

@Test func theFileIsInGlancesFolderUnlessATestSaysOtherwise() {
  #expect(AgentMemory.file(environment: [:], home: "/Users/me").path
    == "/Users/me/Library/Application Support/Glance/memory.sqlite")
  #expect(AgentMemory.file(environment: ["GLANCE_MEMORY_FILE": "/tmp/m.sqlite"], home: "/Users/me").path == "/tmp/m.sqlite")
}
