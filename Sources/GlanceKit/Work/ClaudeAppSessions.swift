import Combine
import Foundation
import GlanceCore

/// Follows the Claude app's session files while the board is on screen. Read only: nothing is ever written there.
@MainActor
public final class ClaudeAppSessions: ObservableObject {
  public nonisolated static let folder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")

  private struct Read: Sendable {
    var modified: Date
    var session: ClaudeAppSession?
  }

  @Published public private(set) var sessions: [ClaudeAppSession] = []
  /// The first read is in (at once, where there is no Claude app).
  @Published public private(set) var loaded = false

  private let folder: URL
  private var files: [String: Read] = [:]
  private var watcher: FolderWatcher?
  private var reading = false
  private var again = false
  private var running = false

  public init(folder: URL = ClaudeAppSessions.folder) { self.folder = folder }

  public func start() {
    guard !running else { return }
    running = true
    watcher = FolderWatcher(path: folder.path, debounce: 1) { [weak self] _ in self?.read() }
    read()
  }

  public func stop() {
    running = false
    watcher?.stop()
    watcher = nil
  }

  /// Reads the files whose time moved, off the main thread.
  private func read() {
    guard running else { return }
    if reading { again = true; return }
    reading = true
    let (folder, before) = (folder, files)
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let next = Self.scan(folder, before: before)
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self else { return }
          self.reading = false
          self.files = next
          let sessions = next.values.compactMap(\.session).sorted { $0.id < $1.id }
          if self.sessions != sessions { self.sessions = sessions }
          if !self.loaded { self.loaded = true }
          if self.again {
            self.again = false
            self.read()
          }
        }
      }
    }
  }

  private nonisolated static func scan(_ folder: URL, before: [String: Read]) -> [String: Read] {
    var next: [String: Read] = [:]
    let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
    for case let url as URL in found ?? FileManager.DirectoryEnumerator() {
      let name = url.lastPathComponent
      guard name.hasPrefix("local_"), name.hasSuffix(".json"),
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
      if let known = before[url.path], known.modified == modified {
        next[url.path] = known
        continue
      }
      let session = (try? Data(contentsOf: url)).flatMap(ClaudeAppSession.init(file:))
      // Caught half written: what was known stands until the next change.
      next[url.path] = Read(modified: modified, session: session ?? before[url.path]?.session)
    }
    return next
  }
}
