import Foundation

/// Which project a session, a note or a fact belongs to.
public enum MemoryProject {
  /// `folder`'s git repository, or the main one when that is a linked worktree; the folder itself outside git. Nil for
  /// what is no project: `/`, the home folder, and Glance's own folder, where the orb assistant runs.
  public static func of(_ folder: String, home: String = NSHomeDirectory()) -> String? {
    var root = ProjectRoot.find(from: folder, home: home)
    if let git = GitCommonDir.of(root: URL(fileURLWithPath: root)), git.linked, git.commonDir.lastPathComponent == ".git" {
      root = git.commonDir.deletingLastPathComponent().path
    }
    // As the disk spells it: a session started in "code/app" is in "Code/app".
    if let real = realpath(root, nil) {
      root = String(cString: real)
      free(real)
    }
    return root == "/" || root == home || root.hasPrefix(home + "/Library/Application Support/Glance/") ? nil : root
  }

  /// The folder Claude Code named `name` after ("-Users-me-Code-app"). The name can't be turned back ("/", "." and "-"
  /// all became "-"), so this looks for the folder on disk that gives it; nil when that is gone.
  static func folder(named name: String, in base: String = "") -> String? {
    let paths = ((try? FileManager.default.contentsOfDirectory(atPath: base + "/")) ?? []).map { base + "/" + $0 }
    if let folder = paths.first(where: { ClaudeProjectFolder.name(for: $0) == name }) { return folder }
    for path in paths where name.hasPrefix(ClaudeProjectFolder.name(for: path) + "-") {
      if let folder = folder(named: name, in: path) { return folder }
    }
    return nil
  }
}
