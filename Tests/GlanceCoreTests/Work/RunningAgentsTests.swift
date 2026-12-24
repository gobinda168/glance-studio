import Foundation
import Testing
@testable import GlanceCore

@Suite struct RunningAgentsTests {
  /// A session's transcript with one agent beside it.
  func read(meta: String = #"{"description":"Check the page","agentType":"Explore"}"#, last: String = #"{"type":"assistant"}"#,
            claudeStarted: Double? = -60, quiet: Double = 0) throws -> [RunningAgent] {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("agents-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let folder = base.appendingPathComponent("s1/subagents")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try meta.write(to: folder.appendingPathComponent("agent-a1.meta.json"), atomically: true, encoding: .utf8)
    try ("{\"type\":\"user\"}\n" + last + "\n").write(to: folder.appendingPathComponent("agent-a1.jsonl"), atomically: true, encoding: .utf8)
    return RunningAgents.read(transcript: base.appendingPathComponent("s1.jsonl").path,
                              claudeStarted: claudeStarted.map { Date().addingTimeInterval($0) }, now: Date().addingTimeInterval(quiet))
  }

  @Test func anUnfinishedOneRuns() throws {
    #expect(try read().map(\.title) == ["Check the page"])
    #expect(try read(meta: #"{"agentType":"Explore"}"#).map(\.title) == ["Explore"])
  }

  @Test func eachOfTheseIsOver() throws {
    #expect(try read(meta: #"{"description":"x","finished":true}"#).isEmpty)
    #expect(try read(last: #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#).isEmpty)
    // Its `claude` went, and another one runs the session now.
    #expect(try read(claudeStarted: 60).isEmpty)
    // Which process runs the session isn't known: no guess.
    #expect(try read(claudeStarted: nil).isEmpty)
    #expect(try read(quiet: 3700).isEmpty)
    #expect(try read(meta: "not json").isEmpty)
  }

  @Test func theWordsInAnEarlierLineDontEndIt() throws {
    #expect(try read(last: "{\"text\":\"Request interrupted by user\"}\n{\"type\":\"assistant\"}").count == 1)
  }

  @Test func aSessionWithoutAgentsHasNone() {
    #expect(RunningAgents.read(transcript: "/nowhere/s.jsonl", claudeStarted: Date(), now: Date()).isEmpty)
  }
}
