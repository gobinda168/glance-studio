import Foundation

/// Where a repository's local branches are against its default base, read once for all of them.
public struct BranchStates: Equatable, Sendable {
  public enum State: Equatable, Sendable {
    /// Its commits came back through a merge commit.
    case merged
    /// Its tip is a commit of the base's own line: a branch with no commits yet, or one merged by fast-forward. git can't
    /// tell the two apart, so neither is offered for removal.
    case nothingNew
    case unmerged
  }

  private var tips: [String: String] = [:]
  private var line: Set<String> = []

  /// Blocking git: never on the main thread.
  public init(mainRoot: String) {
    let base = WorktreeActions.defaultBase(repoRoot: mainRoot)
    self.init(merged: GitRun.text(mainRoot, ["for-each-ref", "--merged=" + base, "--format=%(refname) %(objectname)", "refs/heads"]),
              line: GitRun.text(mainRoot, ["rev-list", "--first-parent", base, "--"]))
  }

  /// Nothing is merged unless both were read: without the base's line, a new branch would look merged.
  init(merged: String?, line: String?) {
    guard let merged, let line, !line.isEmpty else { return }
    self.line = Set(line.split(separator: "\n").map(String.init))
    for row in merged.split(separator: "\n") {
      let parts = row.split(separator: " ")
      if parts.count == 2, parts[0].hasPrefix("refs/heads/") { tips[String(parts[0].dropFirst("refs/heads/".count))] = String(parts[1]) }
    }
  }

  public func state(of branch: String?) -> State {
    guard let tip = branch.flatMap({ tips[$0] }) else { return .unmerged }
    return line.contains(tip) ? .nothingNew : .merged
  }
}
