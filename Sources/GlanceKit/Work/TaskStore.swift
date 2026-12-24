import Combine
import Foundation
import GlanceCore

/// What the tasks board keeps beside the to-dos (`Captures/tasks.json`): each task's Claude sessions, its project and when
/// it was done. The to-dos themselves stay `CaptureStore`'s. An entry goes only when its to-do is deleted here; one whose
/// to-do isn't there is kept, so a to-do file that failed to load costs nothing.
@MainActor
public final class TaskStore: ObservableObject {
  public static let shared = TaskStore(folder: CaptureStore.folderURL)

  @Published public private(set) var info: [String: TaskInfo]
  /// False when the file is there and can't be read: it is never written over, and changes last until Studio quits.
  public let isReadable: Bool

  private let url: URL
  private var watch: AnyCancellable?
  private var known: [UUID: Bool]?

  public init(folder: URL) {
    url = folder.appendingPathComponent("tasks.json")
    if FileManager.default.fileExists(atPath: url.path) {
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      let saved = (try? Data(contentsOf: url)).flatMap { try? decoder.decode([String: TaskInfo].self, from: $0) }
      info = saved ?? [:]
      isReadable = saved != nil
      if saved == nil { NSLog("Glance: tasks.json can't be read; it is left as it is") }
    } else {
      info = [:]
      isReadable = true
    }
  }

  public func info(_ task: UUID) -> TaskInfo { info[task.uuidString] ?? TaskInfo() }

  /// The task a session is on.
  public func task(of session: String) -> UUID? {
    info.first { $0.value.sessions.contains { $0.id == session } }.flatMap { UUID(uuidString: $0.key) }
  }

  /// Puts a session on a task. It is on one task at most, so it leaves any other.
  public func attach(_ session: String, name: String? = nil, to task: UUID) {
    change { info in
      guard info[task.uuidString]?.sessions.contains(where: { $0.id == session }) != true else { return }
      for key in info.keys { info[key]?.sessions.removeAll { $0.id == session } }
      info[task.uuidString, default: TaskInfo()].sessions.append(TaskSession(id: session, name: name))
    }
  }

  public func detach(_ sessions: [String], from task: UUID) {
    change { $0[task.uuidString]?.sessions.removeAll { sessions.contains($0.id) } }
  }

  /// `/clear` gave the session in a tab a new id: the task it was on gets the new one too.
  public func carry(from old: String, to new: String) {
    guard old != new, let task = task(of: old), self.task(of: new) == nil else { return }
    attach(new, to: task)
  }

  public func setProject(_ project: String?, for task: UUID) {
    change { $0[task.uuidString, default: TaskInfo()].project = project }
  }

  public func setTicket(_ ticket: String, for task: UUID) {
    change { $0[task.uuidString, default: TaskInfo()].ticket = ticket }
  }

  /// Ticked again after new work brought a done task back: only what happens from now on returns it.
  public func markDone(_ task: UUID, at now: Date = Date()) {
    change { $0[task.uuidString, default: TaskInfo()].doneAt = now }
  }

  // MARK: Following the to-dos

  /// Watches the to-dos: one marked done gets `doneAt`, one opened again loses it, a deleted one's entry goes. The value
  /// sent is the one to go by, as it arrives before the store has it.
  public func follow(_ todos: some Publisher<[Captures.Todo], Never>) {
    watch = todos.sink { [weak self] todos in MainActor.assumeIsolated { self?.todosChanged(todos, now: Date()) } }
  }

  public func stopFollowing() {
    watch = nil
    known = nil
  }

  func todosChanged(_ todos: [Captures.Todo], now: Date) {
    let before = known
    let next = Dictionary(todos.map { ($0.id, $0.done) }, uniquingKeysWith: { first, _ in first })
    known = next
    guard before != next else { return }
    change { info in
      for (id, done) in next {
        let key = id.uuidString
        if done {
          // Done before this run (an older build did it): the time it's first seen, and only where a session could return it.
          guard info[key]?.doneAt == nil, before?[id] == false || info[key]?.sessions.isEmpty == false else { continue }
          info[key, default: TaskInfo()].doneAt = now
        } else if info[key]?.doneAt != nil {
          info[key]?.doneAt = nil
        }
      }
      for id in before?.keys.filter({ next[$0] == nil }) ?? [] { info[id.uuidString] = nil }
    }
  }

  private func change(_ edit: (inout [String: TaskInfo]) -> Void) {
    var next = info
    edit(&next)
    guard next != info else { return }
    info = next
    guard isReadable else { return }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try encoder.encode(next).write(to: url, options: .atomic)
    } catch {
      NSLog("Glance: couldn't save tasks.json: %@", error.localizedDescription)
    }
  }
}
