import Foundation
import Testing
@testable import GlanceCore

private let home = "/Users/me"
private let surface = "11111111-2222-3333-4444-555555555555"

private func payload(event: String = "SessionStart", path: String = "/Users/me/.claude/projects/-a/s1.jsonl") -> Data {
  Data(#"{"hook_event_name":"\#(event)","session_id":"s1","transcript_path":"\#(path)","cwd":"/a","source":"clear"}"#.utf8)
}

@Test func aSessionStartFileLinksItsSurface() {
  let link = SessionLink.parse(fileName: "\(surface).json", data: payload(), home: home)
  #expect(link == SessionLink(surface: UUID(uuidString: surface)!, sessionID: "s1",
                              transcriptPath: "/Users/me/.claude/projects/-a/s1.jsonl", cwd: "/a", source: "clear"))
}

@Test func linkFilesThatArentSafeAreIgnored() {
  #expect(SessionLink.parse(fileName: "not-a-uuid.json", data: payload(), home: home) == nil)
  #expect(SessionLink.parse(fileName: ".\(surface).123", data: payload(), home: home) == nil) // a temp file mid-write
  #expect(SessionLink.parse(fileName: "\(surface).json", data: payload(event: "Stop"), home: home) == nil)
  #expect(SessionLink.parse(fileName: "\(surface).json", data: payload(path: "/etc/passwd"), home: home) == nil)
  #expect(SessionLink.parse(fileName: "\(surface).json",
                            data: payload(path: "/Users/me/.claude/projects/../../x.jsonl"), home: home) == nil)
  #expect(SessionLink.parse(fileName: "\(surface).json", data: Data("{".utf8), home: home) == nil)
}

// `claude --resume` of a session that still runs in the background becomes `claude attach <job>`, which fires no hook.
private let attach = ["/opt/claude-code/bin/claude.exe", "attach", "5e8a6d76"]

private func job(_ path: String = "/Users/me/.claude/projects/-a/s2.jsonl") -> Data {
  Data(#"{"daemonShort":"5e8a6d76","sessionId":"s1","resumeSessionId":"s2","linkScanPath":"\#(path)","cwd":"/a","state":"working"}"#.utf8)
}

@Test func anAttachedTerminalLinksToTheJobsCurrentSession() throws {
  let id = UUID(uuidString: surface)!
  var asked: [String] = []
  let link = try #require(SessionLink.attached(surface: id, executable: nil, arguments: attach, home: home) { asked.append($0); return job() })
  #expect(asked == ["/Users/me/.claude/jobs/5e8a6d76/state.json"])
  // After a /clear the job goes on in another session: s2, not the s1 it started as.
  #expect(link == SessionLink(surface: id, sessionID: "s2", transcriptPath: "/Users/me/.claude/projects/-a/s2.jsonl", cwd: "/a", source: "resume"))
  // Written to the links folder it reads back the same.
  #expect(try SessionLink.parse(fileName: "\(surface).json", data: link.fileData(), home: home) == link)
}

@Test func onlyAnAttachOfASafeJobLinks() {
  let id = UUID(uuidString: surface)!
  func link(_ arguments: [String], _ data: Data? = job()) -> SessionLink? {
    SessionLink.attached(surface: id, executable: nil, arguments: arguments, home: home) { _ in data }
  }
  #expect(link(["claude", "--resume", "5e8a6d76"]) == nil)
  #expect(link(["vim", "attach", "5e8a6d76"]) == nil)
  #expect(link(["claude", "attach"]) == nil)
  #expect(link(["claude", "attach", "../../x"]) == nil)
  #expect(link(attach, nil) == nil)
  #expect(link(attach, Data("{".utf8)) == nil)
  #expect(link(attach, job("/etc/passwd")) == nil)
}
