import Foundation
import GlanceCore

/// Puts sorted sessions into the to-dos and the tasks kept beside them, and takes back only what it did.
@MainActor
public struct SessionSorter {
  let todos: CaptureStore
  let tasks: TaskStore
  private var made: [UUID] = []
  private var joined: [(task: UUID, sessions: [String])] = []
  /// Sessions that went where they were sent.
  public private(set) var count = 0

  public init(todos: CaptureStore, tasks: TaskStore) {
    self.todos = todos
    self.tasks = tasks
  }

  /// Throws when a to-do couldn't be saved; what was done before that stands, and `undo` takes it back.
  /// `project`: the main checkout for a new task's sessions, when it is known.
  public mutating func apply(_ groups: [SessionSort.Group], project: ([String]) -> String?) throws {
    for group in groups where !group.picks.isEmpty {
      switch group.goal {
      case .new(let name):
        guard let id = try todos.addTodo(name, source: nil, status: .doing) else { continue }
        made.append(id)
        if let project = project(group.picks.map(\.id)) { tasks.setProject(project, for: id) }
        group.picks.forEach { tasks.attach($0.id, name: $0.name, to: id) }
        count += group.picks.count
      case .task(let task):
        joined.append((task.id, group.picks.map(\.id)))
        group.picks.forEach { tasks.attach($0.id, name: $0.name, to: task.id) }
        count += group.picks.count
      case .finished:
        // A task each: every one comes back by itself when there is new work in it.
        for pick in group.picks {
          guard let id = try todos.addTodo(pick.name, source: nil, status: .done) else { continue }
          made.append(id)
          tasks.attach(pick.id, name: pick.name, to: id)
          tasks.markDone(id)
          count += 1
        }
      }
    }
  }

  public func undo() {
    for join in joined { tasks.detach(join.sessions, from: join.task) }
    for id in made { if let todo = todos.todo(id) { todos.remove(todo) } }
  }
}
