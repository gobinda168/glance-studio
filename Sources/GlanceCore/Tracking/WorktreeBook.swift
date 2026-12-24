import Foundation

/// One worktree of a repository with what the tracking hooks know about it.
public struct WorktreeInfo: Equatable, Sendable {
  public var path: String
  public var branch: String?
  public var isMain: Bool
  public var files: [AttributedFile]
  public var sessions: [TrackedSession]
  /// The ids of `sessions` that are live.
  public var live: Set<String>
  /// Merged, clean and idle: it may be offered for removal.
  public var merged: Bool
  public var tooMany: Bool
  public var warning: Bool
  /// Lines added and removed against HEAD (`git diff HEAD --numstat`; untracked files aren't counted).
  public var added: Int
  public var removed: Int
  /// Where its branch is against the default base, whatever else is in the worktree.
  public var state: BranchStates.State = .unmerged
  /// Another worktree's folder is inside this one.
  public var holdsAnother = false
  public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

/// A repository with tracking state and all of its worktrees, the main one first.
public struct RepoTree: Equatable, Sendable {
  /// The common git folder.
  public var repo: String
  public var name: String
  public var main: String
  public var worktrees: [WorktreeInfo]
  /// Sessions whose worktree git no longer lists (removed, branch deleted): they stay on the board.
  public var orphans: [TrackedSession] = []
}

/// What the Worktrees view draws (spec §3): every repository with tracking state, all of its worktrees from git,
/// each with its uncommitted files by author and its sessions.
public enum WorktreeBook {
  public struct Listed: Equatable, Sendable {
    public var path: String
    public var branch: String?
    public var isMain: Bool
  }

  /// `git worktree list --porcelain`: the first block is the main worktree.
  public static func parseList(_ output: String) -> [Listed] {
    var listed: [Listed] = []
    var path: String?
    var branch: String?
    func flush() {
      if let path { listed.append(Listed(path: path, branch: branch, isMain: listed.isEmpty)) }
      path = nil
      branch = nil
    }
    for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
      if line.hasPrefix("worktree ") {
        flush()
        path = String(line.dropFirst("worktree ".count))
      } else if line.hasPrefix("branch refs/heads/") {
        branch = String(line.dropFirst("branch refs/heads/".count))
      } else if line.isEmpty {
        flush()
      }
    }
    flush()
    return listed
  }

  /// A worktree mixes work: files by more than one author, or more than one live session.
  public static func warning(files: [AttributedFile], live: Int) -> Bool {
    Set(files.map(\.author)).count > 1 || live > 1
  }

  /// Total lines added and removed in `git diff --numstat` output (binary files, "-", count as 0).
  public static func numstat(_ output: String) -> (Int, Int) {
    output.split(separator: "\n").reduce((0, 0)) { total, line in
      let fields = line.split(separator: "\t")
      guard fields.count >= 2 else { return total }
      return (total.0 + (Int(fields[0]) ?? 0), total.1 + (Int(fields[1]) ?? 0))
    }
  }

  /// Whether a worktree may be offered for removal: not the main one, its status was read in full, nothing is
  /// uncommitted and no session is live in it, and its branch is merged. `merged` runs last.
  public static func removable(isMain: Bool, statusRead: Bool, tooMany: Bool, files: Int, live: Int,
                               merged: () -> Bool) -> Bool {
    !isMain && statusRead && !tooMany && files == 0 && live == 0 && merged()
  }

  /// Every repository the ledger knows, with its worktrees read from git now. A repository git can't list (moved or
  /// deleted) is left out. git is pointed at the common git folder itself (`--git-dir`), so a submodule or a
  /// repository whose git folder isn't `<main>/.git` lists its own worktrees.
  /// `files: false` leaves out what each worktree has changed (three git commands apiece): who runs where is all the pet's
  /// count needs, and that is read all day.
  public static func load(ledger: Ledger = Ledger(), files readsFiles: Bool = true, alive: (Int32) -> Bool = ProcessTree.isClaude) -> [RepoTree] {
    ledger.repos().compactMap { tree(repo: $0, ledger: ledger, files: readsFiles, alive: alive) }
  }

  /// One repository, read now; `only` leaves out its other worktrees.
  public static func tree(repo: String, only: String? = nil, ledger: Ledger = Ledger(), files readsFiles: Bool = true,
                          alive: (Int32) -> Bool = ProcessTree.isClaude) -> RepoTree? {
    let state = ledger.state(repo: repo)
    let anywhere = URL(fileURLWithPath: repo).deletingLastPathComponent().path
    guard let list = GitRun.text(anywhere, ["--git-dir=" + repo, "worktree", "list", "--porcelain"]) else {
      return nil
    }
    let listed = parseList(list)
    guard let main = listed.first?.path else { return nil }
    let branches = readsFiles ? BranchStates(mainRoot: main) : nil
    let worktrees = listed.filter { only == nil || $0.path == only }.map { item -> WorktreeInfo in
      let read = readsFiles ? Fingerprint.current(root: item.path, previous: state.fingerprints[item.path]) : nil
      let fingerprint = read ?? Fingerprint()
      let files = Uncommitted.attribute(fingerprint, authors: state.authors[item.path] ?? [:])
      let sessions = state.sessions.values.filter { $0.worktree == item.path }.sorted { $0.started > $1.started }
      let live = Set(sessions.filter { $0.isLive(alive) }.map(\.id))
      // git deletes ignored files without asking, and the Claude app keeps its worktrees in an ignored folder.
      let holdsAnother = listed.contains { $0.path.hasPrefix(item.path + "/") }
      let merged = !holdsAnother && removable(isMain: item.isMain, statusRead: read != nil, tooMany: fingerprint.tooMany,
                                              files: files.count, live: live.count) {
        branches?.state(of: item.branch) == .merged
      }
      let lines = files.isEmpty ? (0, 0) : numstat(GitRun.text(item.path, ["diff", "HEAD", "--numstat"]) ?? "")
      return WorktreeInfo(path: item.path, branch: item.branch, isMain: item.isMain, files: files,
                          sessions: sessions, live: live, merged: merged, tooMany: fingerprint.tooMany,
                          warning: warning(files: files, live: live.count), added: lines.0, removed: lines.1,
                          state: branches?.state(of: item.branch) ?? .unmerged, holdsAnother: holdsAnother)
    }
    let listedPaths = Set(listed.map(\.path))
    let orphans = state.sessions.values.filter { !listedPaths.contains($0.worktree) }.sorted { $0.started > $1.started }
    return RepoTree(repo: repo, name: URL(fileURLWithPath: main).lastPathComponent, main: main, worktrees: worktrees, orphans: orphans)
  }

  /// Deletes a merged worktree's folder and local branch, if all that made it safe still holds this moment; nil when both
  /// are gone. Blocking: never on the main thread.
  public static func removeMerged(_ path: String, repo: String, ledger: Ledger = Ledger(), alive: (Int32) -> Bool = ProcessTree.isClaude,
                                  served: (String) -> Bool = { LocalServers.runs(in: $0) }) -> WorktreeActions.Failure? {
    guard let tree = tree(repo: repo, only: path, ledger: ledger, alive: alive), let info = tree.worktrees.first else {
      return .init(message: "it isn't there any more")
    }
    guard info.merged else {
      return .init(message: info.isMain ? "it's the main checkout" : !info.live.isEmpty ? "a session is running in it"
        : info.tooMany || !info.files.isEmpty ? "it has uncommitted changes" : info.holdsAnother ? "another worktree is inside it"
        : info.state == .merged ? "git couldn't read it" : "its branch isn't merged")
    }
    if served(path) { return .init(message: "a server is running in it") }
    return WorktreeActions.remove(worktree: path, branch: info.branch, mainRoot: tree.main)
  }
}
