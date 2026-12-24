import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

// The Glance view follows a transcript from its last 16 MB; the board follows many, so each starts from a smaller tail.

@Suite struct TimelineFeedTests {
  @MainActor @Test func aFeedCanStartFromASmallerTail() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("t.jsonl")
    let old = String(repeating: #"{"type":"system","subtype":"x"}"# + "\n", count: 2_000)
    let last = #"{"type":"user","uuid":"u1","timestamp":"2026-11-02T10:00:00Z","message":{"role":"user","content":"hello"}}"# + "\n"
    try Data((old + last).utf8).write(to: file)
    let feed = TimelineFeed(initialLimit: 1024)
    var seen: SessionTimeline?
    feed.onChange = { seen = $0 }
    feed.follow(file.path, root: nil)
    for _ in 0..<50 where seen == nil { try await Task.sleep(for: .milliseconds(100)) }
    feed.stop()
    #expect(seen?.truncated == true)
    #expect(seen?.rows.count == 1)
  }

  /// The board follows a session all day: old rows go, the latest stay.
  @MainActor @Test func aRollingFeedDropsWhatIsOld() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    func line(_ n: Int) -> String {
      #"{"type":"user","uuid":"u\#(n)","timestamp":"2026-11-02T10:00:00Z","message":{"role":"user","content":"message \#(n)"}}"# + "\n"
    }
    try Data(line(0).utf8).write(to: file)
    let feed = TimelineFeed(initialLimit: 1024, rolls: true), whole = TimelineFeed()
    var seen: SessionTimeline?, all: SessionTimeline?
    feed.onChange = { seen = $0 }
    whole.onChange = { all = $0 }
    feed.follow(file.path, root: nil)
    whole.follow(file.path, root: nil)
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    for batch in 0..<10 {
      let last = batch * 10 + 10
      _ = try handle.seekToEnd()
      try handle.write(contentsOf: Data((batch * 10 + 1...last).map(line).joined().utf8))
      for _ in 0..<100 where seen?.rows.last?.id.contains("u\(last)") != true || all?.rows.last?.id.contains("u\(last)") != true {
        try await Task.sleep(for: .milliseconds(50))
      }
    }
    feed.stop()
    whole.stop()
    #expect(seen?.rows.last?.id == all?.rows.last?.id)
    #expect(all?.rows.count == 101)
    #expect((1...50).contains(seen?.rows.count ?? 0))
  }
}
