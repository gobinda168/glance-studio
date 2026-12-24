import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

@MainActor @Suite struct ClaudeAppSessionsTests {
  func until(_ done: () -> Bool) async throws {
    for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(100)) }
  }

  @Test func followsTheFilesAndKeepsWhatAHalfWrittenOneSaid() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("claude-app-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let inner = folder.appendingPathComponent("a/b"), file = inner.appendingPathComponent("local_x.json")
    try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
    func write(_ title: String) throws {
      try Data(#"{"sessionId":"local_x","cliSessionId":"\#(id)","title":"\#(title)","lastActivityAt":1000}"#.utf8).write(to: file)
    }
    let id = UUID().uuidString.lowercased()
    try write("One")
    try Data("{}".utf8).write(to: inner.appendingPathComponent("tasks.json"))
    let store = ClaudeAppSessions(folder: folder)
    store.start()
    try await until { store.loaded }
    #expect(store.sessions.map(\.title) == ["One"])
    try write("Two")
    try await until { store.sessions.first?.title == "Two" }
    #expect(store.sessions.map(\.title) == ["Two"])
    try Data(#"{"sessionId":"#.utf8).write(to: file)
    try await Task.sleep(for: .seconds(2))
    #expect(store.sessions.map(\.title) == ["Two"])
    store.stop()
  }

  @Test func noClaudeAppIsNoSessions() async throws {
    let store = ClaudeAppSessions(folder: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)"))
    store.start()
    try await until { store.loaded }
    #expect(store.loaded && store.sessions.isEmpty)
  }
}
