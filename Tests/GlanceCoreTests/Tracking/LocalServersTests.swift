import Foundation
import Testing
@testable import GlanceCore

@Suite struct LocalServersTests {
  /// What `KERN_PROCARGS2` hands back: argc, the executable, padding, the arguments, the environment.
  func block(_ arguments: [String], _ environment: [String]) -> Data {
    var data = withUnsafeBytes(of: Int32(arguments.count)) { Data($0) }
    data.append(Data("/usr/bin/node\0\0\0\0".utf8))
    for text in arguments + environment { data.append(Data((text + "\0").utf8)) }
    data.append(0)
    return data
  }

  @Test func onlyTheTwoSessionIdsAreKept() {
    let data = block(["node", "CLAUDE_CODE_SESSION_ID=an-argument"],
                     ["API_TOKEN=secret", "CLAUDE_CODE_SESSION_ID=abc", "CLAUDE_CODE_SESSION_ID_X=no", "CLAUDE_CODE_HOST_SESSION_ID=local_1"])
    let ids = ProcessArguments.claudeIDs(data)
    #expect(ids == ProcessArguments.ClaudeIDs(session: "abc", app: "local_1", isHelper: false))
    #expect(ProcessArguments.parse(data)?.arguments == ["node", "CLAUDE_CODE_SESSION_ID=an-argument"])
    #expect(ProcessArguments.claudeIDs(block(["node"], ["API_TOKEN=secret"])) == .init() && ProcessArguments.claudeIDs(Data([1, 0])) == .init())
    // Claude gives this one to the MCP servers and hooks it runs, never to a command.
    #expect(ProcessArguments.claudeIDs(block(["node"], ["CLAUDE_PROJECT_DIR=/r", "CLAUDE_CODE_SESSION_ID=abc"])).isHelper)
  }

  @Test func whatIsNoDevServer() {
    func out(_ name: String = "node", _ folder: String = "/Users/me/app", _ executable: String = "/opt/node") -> Bool {
      LocalServers.isLeftOut(name: name, folder: folder, executable: executable, home: "/Users/me")
    }
    #expect(!out())
    // Docker carries a session's id once Claude started it: an app runs in / or in the Library.
    #expect(out("com.docker.backend", "/Users/me/Library/Containers/com.docker.docker/Data") && out("node", "/"))
    #expect(!out("node", "/Users/me/LibraryApp"))
    // The Claude app gives a session with no project a folder in there.
    #expect(!out("node", "/Users/me/Library/Application Support/Claude/scratch-workspaces/a/b"))
    #expect(out("claude") && out("claude.exe"))
    #expect(out("Google Chrome for Testing", "/Users/me/app", "/x/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"))
    #expect(out("ghostty", "/Users/me/app", "/Applications/Glance Studio.app/Contents/MacOS/ghostty"))
    // Xcode's own Python is an app bundle too, and runs people's servers.
    #expect(!out("Python", "/Users/me/app", "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"))
  }

  @Test func aServerBelongsToTheDeepestWorktreeItRunsIn() {
    let paths = ["/r/app", "/r/app/.claude/worktrees/x", "/r/app-two"]
    #expect(LocalServers.worktree(of: "/r/app/web", in: paths) == "/r/app" && LocalServers.worktree(of: "/r/app-two", in: paths) == "/r/app-two")
    #expect(LocalServers.worktree(of: "/r/app/.claude/worktrees/x/web", in: paths) == "/r/app/.claude/worktrees/x")
    #expect(LocalServers.worktree(of: "/elsewhere", in: paths) == nil)
  }

  /// A process that listens, in `folder`.
  func listener(in folder: URL, _ environment: [String: String]) throws -> Process {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = ["-c", "import socket,time; s=socket.socket(); s.bind(('127.0.0.1',0)); s.listen(); time.sleep(60)"]
    process.currentDirectoryURL = folder
    process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory()].merging(environment) { $1 }
    try process.run()
    return process
  }

  func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("server-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// What isn't shown as a server still keeps the folder it runs in.
  @Test func whateverListensInAFolderKeepsIt() async throws {
    let folder = try folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect(!LocalServers.runs(in: folder.path))
    let process = try listener(in: folder, ["CLAUDE_PROJECT_DIR": "/r", "CLAUDE_CODE_SESSION_ID": "x"])
    defer { process.terminate() }
    for _ in 0..<100 where !LocalServers.runs(in: folder.path) { try await Task.sleep(for: .milliseconds(100)) }
    #expect(LocalServers.runs(in: folder.path) && LocalServers.runs(in: folder.deletingLastPathComponent().path) && !LocalServers.runs(in: folder.path + "/web"))
    #expect(LocalServers.read(pids: [process.processIdentifier]).isEmpty)
  }

  /// A real one, in a temporary folder.
  @Test func findsAndStopsAServer() async throws {
    let folder = try folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let process = try listener(in: folder, ["CLAUDE_CODE_SESSION_ID": "test-session", "SECRET": "x"])
    defer { process.terminate() }
    var found: LocalServer?
    for _ in 0..<100 where found == nil {
      try await Task.sleep(for: .milliseconds(100))
      found = LocalServers.read(pids: [process.processIdentifier]).first
    }
    let server = try #require(found)
    #expect(server.session == "test-session" && server.port > 0 && LocalServers.isRunning(server))
    #expect(BoardWorktrees.key(server.folder) == BoardWorktrees.key(folder.path))
    // The process id went to another program, or the port to another process: nothing is stopped.
    var other = server
    other.started += 1
    #expect(!LocalServers.stop(other) && process.isRunning)
    other = server
    other.port += 1
    #expect(!LocalServers.stop(other) && process.isRunning)
    // Not one a session started.
    other = server
    other.session = nil
    #expect(!LocalServers.stop(other) && process.isRunning)
    #expect(LocalServers.stop(server))
    process.waitUntilExit()
    #expect(!LocalServers.isRunning(server))
  }
}
