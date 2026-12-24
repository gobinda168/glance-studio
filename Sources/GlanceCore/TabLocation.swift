import Foundation

/// Whether a folder is a linked worktree, read from its `.git` file (no git process).
public enum TabLocation {
  /// The main checkout's folder name when `root` is a linked worktree: its `.git` is a file pointing into the main
  /// repository's `.git/worktrees/`. A submodule's `.git` file points into `.git/modules/` instead.
  public static func repository(ofLinkedWorktree root: String) -> String? {
    let dotGit = root + "/.git"
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDirectory), !isDirectory.boolValue,
          let pointer = try? String(contentsOfFile: dotGit, encoding: .utf8),
          let line = pointer.split(separator: "\n").first, line.hasPrefix("gitdir:") else { return nil }
    let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
    let worktrees = URL(fileURLWithPath: target.hasPrefix("/") ? target : root + "/" + target).standardizedFileURL
      .deletingLastPathComponent()
    guard worktrees.lastPathComponent == "worktrees" else { return nil }
    return worktrees.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
  }
}
