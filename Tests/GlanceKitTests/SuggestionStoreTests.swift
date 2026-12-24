import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

@MainActor @Suite struct SuggestionStoreTests {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("suggestions-" + UUID().uuidString)

  func line(_ title: String, uuid: String) -> String {
    let value: [String: Any] = ["type": "assistant", "uuid": uuid, "timestamp": "2026-12-24T10:00:00.000Z", "message": ["content": [["type": "text", "text": "Done.\n\n```suggest\n\(title): why\n```"]]]]
    return String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)! + "\n"
  }
  func transcript(_ text: String) throws -> String {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent("t.jsonl"); try text.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }
  func append(_ text: String, to path: String) throws {
    let file = try FileHandle(forWritingTo: URL(fileURLWithPath: path)); try file.seekToEnd(); try file.write(contentsOf: Data(text.utf8)); try file.close()
  }

  @Test func aTranscriptIsReadOnFromWhereItWas() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = try transcript(line("One", uuid: "a")), store = SuggestionStore(folder: folder)
    await store.read([.init(session: "s", transcript: path, project: nil)])
    #expect(store.list.items.map(\.title) == ["One"])
    // Half a line is left for the next time.
    let next = line("Two", uuid: "b"), cut = next.index(next.startIndex, offsetBy: 40)
    try append(String(next[..<cut]), to: path)
    await store.read([.init(session: "s", transcript: path, project: nil)])
    #expect(store.list.items.count == 1)
    try append(String(next[cut...]), to: path)
    await store.read([.init(session: "s", transcript: path, project: nil)])
    #expect(Set(store.list.items.map(\.title)) == ["One", "Two"])
  }

  @Test func aDismissedOneStaysAwayAfterARestart() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = try transcript(line("One", uuid: "a") + line("Two", uuid: "b"))
    let store = SuggestionStore(folder: folder)
    await store.read([.init(session: "s", transcript: path, project: nil)])
    store.remove("a-0")
    let again = SuggestionStore(folder: folder)
    #expect(again.list.items.map(\.title) == ["Two"])
    // The transcript was written anew (a compaction, a restored backup): shorter than where the reading was.
    _ = try transcript(line("One", uuid: "a"))
    await again.read([.init(session: "s", transcript: path, project: nil)])
    #expect(again.list.items.map(\.title) == ["Two"])
  }

  @Test func aFileThatCantBeReadIsLeftAsItIs() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = try transcript(line("One", uuid: "a")), file = folder.appendingPathComponent("suggestions.json")
    try "not json".write(to: file, atomically: true, encoding: .utf8)
    let store = SuggestionStore(folder: folder)
    await store.read([.init(session: "s", transcript: path, project: nil)])
    #expect(store.list.items.count == 1)
    #expect(try String(contentsOf: file, encoding: .utf8) == "not json")
  }
}
