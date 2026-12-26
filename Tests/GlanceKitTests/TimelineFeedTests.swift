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

  /// Hyperviz clears its page when Claude restarts in the same chat, then needs all of it again with nothing new written.
  @MainActor @Test func aStoppedFeedReadsTheSameTranscriptAgain() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jsonl")
    defer { try? FileManager.default.removeItem(at: file) }
    let line = #"{"type":"user","uuid":"u1","timestamp":"2026-12-25T10:00:00Z","message":{"role":"user","content":"hello"}}"# + "\n"
    try Data(line.utf8).write(to: file)
    let feed = TimelineFeed()
    var seen: SessionTimeline?
    feed.onChange = { seen = $0 }
    for _ in 0..<2 {
      seen = nil
      feed.stop()
      feed.follow(file.path, root: nil)
      for _ in 0..<50 where seen == nil { try await Task.sleep(for: .milliseconds(100)) }
      #expect(seen?.rows.count == 1)
    }
    feed.stop()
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

  /// Cancelled before Claude said anything, a question gets no end in the transcript: Claude's own state has it.
  @MainActor @Test func aQuestionCancelledBeforeAnyAnswerEnds() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let project = home.appendingPathComponent("projects/p"), sessions = home.appendingPathComponent("sessions")
    for folder in [project, sessions] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    let asked = ISO8601DateFormatter().date(from: "2026-12-25T16:46:03Z")!
    func state(_ status: String, _ after: Double, session: String = "s1", file: String = "1.json") throws {
      try Data(#"{"pid":1,"sessionId":"\#(session)","status":"\#(status)","statusUpdatedAt":\#(Int((asked.timeIntervalSince1970 + after) * 1000))}"#.utf8)
        .write(to: sessions.appendingPathComponent(file))
    }
    let file = project.appendingPathComponent("s1.jsonl")
    try Data((#"{"type":"user","uuid":"u1","timestamp":"2026-12-25T16:46:03Z","message":{"role":"user","content":"hello"}}"# + "\n").utf8).write(to: file)
    // Idle from before the question, and another session's.
    try state("idle", -5)
    try state("idle", 9, session: "s2", file: "2.json")
    let feed = TimelineFeed()
    var seen: SessionTimeline?
    feed.onChange = { seen = $0 }
    feed.follow(file.path, root: nil)
    defer { feed.stop() }
    try await Task.sleep(for: .milliseconds(1500))
    #expect(seen?.live.working == true)
    try state("busy", 0)
    try await Task.sleep(for: .milliseconds(1200))
    #expect(seen?.live.working == true)
    try state("idle", 3)
    for _ in 0..<50 where seen?.live.working != false { try await Task.sleep(for: .milliseconds(100)) }
    #expect(seen?.live.working == false)
    #expect(seen?.rows.count == 1)
  }
}
