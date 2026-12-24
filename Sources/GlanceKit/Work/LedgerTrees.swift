import Combine
import Foundation
import GlanceCore

/// Which Claude session runs in which worktree, read when the ledger's files change. Unlike the Worktrees pages' model it
/// never asks what the files in a worktree look like, so it can stay on all day.
@MainActor
public final class LedgerTrees: ObservableObject {
  @Published public private(set) var trees: [RepoTree] = []

  private let ledger: Ledger
  private let gap: TimeInterval
  private var watcher: FolderWatcher?
  private var pending: DispatchWorkItem?
  private var read = Date.distantPast
  private var reading = false
  private var running = false

  /// `gap`: the least time between two reads.
  public init(ledger: Ledger = Ledger(), gap: TimeInterval = 5) {
    self.ledger = ledger
    self.gap = gap
  }

  public func start() {
    guard !running else { return }
    running = true
    refresh()
  }

  public func stop() {
    running = false
    watcher?.stop()
    watcher = nil
    pending?.cancel()
    pending = nil
  }

  /// Reads soon. Also for what writes nothing here: a `claude` that was killed.
  public func refresh() {
    guard running else { return }
    // Each batch asks, none waits for quiet: several sessions at work write all the time. The folder comes with the first
    // tracked repository.
    if watcher == nil {
      watcher = FolderWatcher(path: ledger.folder.path, debounce: 0, accept: { [weak self] _ in
        self?.changes += 1
        self?.refresh()
        return false
      }) { _ in }
    }
    guard pending == nil, !reading else { return }
    let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.load() } }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + max(0, gap - Date().timeIntervalSince(read)), execute: work)
  }

  private func load() {
    pending = nil
    reading = true
    let before = changes
    let ledger = ledger
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let trees = WorktreeBook.load(ledger: ledger, files: false)
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self else { return }
          self.reading = false
          self.read = Date()
          guard self.running else { return }
          if self.trees != trees { self.trees = trees }
          if self.changes != before { self.refresh() }
        }
      }
    }
  }

  /// Counts the changes heard of, so one that came during a read is read again.
  private var changes = 0
}
