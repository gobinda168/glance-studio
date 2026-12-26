import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

@Test func aLinkIsWrittenOnlyWhenItsSessionChanged() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let surface = UUID(), home = "/Users/me"
  func link(_ id: String) -> SessionLink {
    SessionLink(surface: surface, sessionID: id, transcriptPath: "\(home)/.claude/projects/-a/\(id).jsonl", cwd: "/a", source: "resume")
  }
  #expect(SessionLinkFolder.write(link("s1"), in: folder, home: home))
  #expect(!SessionLinkFolder.write(link("s1"), in: folder, home: home))
  #expect(SessionLinkFolder.write(link("s2"), in: folder, home: home))
  #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["\(surface.uuidString).json"])
}

/// A background session and a `claude -p` inherit the terminal's variables: neither may take over its Hyperviz.
@Test(arguments: [(["CLAUDE_CODE_ENTRYPOINT": "cli"], true),
                  (["CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_JOB_DIR": "/tmp/job"], false),
                  (["CLAUDE_CODE_ENTRYPOINT": "sdk-cli"], false)])
func theHookLinksOnlyTheChatItsTerminalShows(environment: [String: String], links: Bool) throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("links-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  let surface = UUID().uuidString, input = Pipe(), hook = Process()
  hook.executableURL = URL(fileURLWithPath: "/bin/sh")
  hook.arguments = [URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../mods/glance-session/hooks/link.sh").path]
  hook.environment = environment.merging(["PATH": "/usr/bin:/bin", "GLANCE_SURFACE_ID": surface, "GLANCE_SESSION_LINKS": folder.path]) { $1 }
  hook.standardInput = input
  try hook.run()
  // One that doesn't link leaves without reading, so nothing is sent to it.
  if links { input.fileHandleForWriting.write(Data("{}".utf8)) }
  try input.fileHandleForWriting.close()
  hook.waitUntilExit()
  #expect(hook.terminationStatus == 0)
  #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(surface).json").path) == links)
}
