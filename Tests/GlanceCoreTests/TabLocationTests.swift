import Foundation
import Testing
@testable import GlanceCore

private func makeTree(_ files: [String: String]) throws -> String {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent("glance-location-\(UUID().uuidString)")
  for (path, content) in files {
    let url = dir.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try content.write(to: url, atomically: true, encoding: .utf8)
  }
  return dir.path
}

@Test func aMainCheckoutIsNotALinkedWorktree() throws {
  let dir = try makeTree(["acme/.git/HEAD": "ref: refs/heads/main\n", "plain/a.txt": ""])
  #expect(TabLocation.repository(ofLinkedWorktree: dir + "/acme") == nil)
  #expect(TabLocation.repository(ofLinkedWorktree: dir + "/plain") == nil)
}

@Test func aLinkedWorktreeKnowsItsRepository() throws {
  let dir = try makeTree(["acme/.git/worktrees/rotate/HEAD": "ref: refs/heads/priya/rotate-refresh\n"])
  try "gitdir: \(dir)/acme/.git/worktrees/rotate\n".write(toFile: try makeFile(dir, "acme-worktrees/rotate-refresh/.git"),
                                                          atomically: true, encoding: .utf8)
  #expect(TabLocation.repository(ofLinkedWorktree: dir + "/acme-worktrees/rotate-refresh") == "acme")
}

@Test func aRelativeGitdirStillFindsTheRepository() throws {
  let dir = try makeTree(["acme/.git/worktrees/x/HEAD": "ref: refs/heads/x\n",
                          "wt/x/.git": "gitdir: ../../acme/.git/worktrees/x\n"])
  #expect(TabLocation.repository(ofLinkedWorktree: dir + "/wt/x") == "acme")
}

@Test func aSubmoduleIsNotAWorktree() throws {
  let dir = try makeTree(["acme/.git/modules/lib/HEAD": "ref: refs/heads/main\n", "acme/lib/.git": "gitdir: ../.git/modules/lib\n"])
  #expect(TabLocation.repository(ofLinkedWorktree: dir + "/acme/lib") == nil)
}

@Test func aRealGitWorktreeIsRecognised() throws {
  let dir = try makeTree(["acme/a.txt": "a\n"])
  let repo = dir + "/acme"
  func git(_ arguments: String...) { _ = GitRun.data(repo, ["-c", "user.name=t", "-c", "user.email=t@t"] + arguments) }
  git("init", "-q", "-b", "main")
  git("add", ".")
  git("commit", "-qm", "first")
  git("worktree", "add", "-q", dir + "/wt/feature", "-b", "feat/x")
  #expect(TabLocation.repository(ofLinkedWorktree: repo) == nil)
  #expect(TabLocation.repository(ofLinkedWorktree: dir + "/wt/feature") == "acme")
}

private func makeFile(_ dir: String, _ path: String) throws -> String {
  let url = URL(fileURLWithPath: dir).appendingPathComponent(path)
  try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  return url.path
}
