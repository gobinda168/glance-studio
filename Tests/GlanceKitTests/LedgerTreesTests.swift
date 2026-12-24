import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

@Suite struct LedgerTreesTests {
  @MainActor @Test func aSessionShowsWhenTheLedgerChanges() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("trees-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? FileManager.default.removeItem(at: base) }
    let repo = base.appendingPathComponent("app")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    for arguments in [["init", "-q", "-b", "main"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "x"]] {
      let git = Process()
      git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      git.arguments = ["-C", repo.path] + arguments
      try git.run()
      git.waitUntilExit()
    }
    let place = try #require(RepoLocation.find(cwd: repo.path))
    let ledger = Ledger(folder: base.appendingPathComponent("ledger"))
    var state = TrackState(repo: place.commonDir)
    ledger.save(state)

    let model = LedgerTrees(ledger: ledger, gap: 0.2)
    model.start()
    defer { model.stop() }
    func until(_ done: @MainActor () -> Bool) async throws -> Bool {
      for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(50)) }
      return done()
    }
    #expect(try await until { model.trees.count == 1 })
    #expect(model.trees.first?.worktrees.first?.sessions.isEmpty == true)

    state.sessions = ["s": TrackedSession(id: "s", worktree: place.worktree, branch: "main", pid: nil, terminal: nil, task: nil, started: Date(), ended: nil)]
    ledger.save(state)
    #expect(try await until { model.trees.first?.worktrees.first?.sessions.map(\.id) == ["s"] })
  }
}
