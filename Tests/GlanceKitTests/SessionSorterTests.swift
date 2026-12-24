import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

@MainActor @Suite struct SessionSorterTests {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sorter-\(UUID().uuidString)")

  func pick(_ id: String) -> SessionSort.Pick { .init(id: id, name: "Name " + id, was: id) }

  @Test func sortThenUndoTakesBackOnlyItsOwn() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let todos = CaptureStore(folder: folder), tasks = TaskStore(folder: folder)
    tasks.follow(todos.$todos)
    let mine = try #require(try todos.addTodo("Mine", source: nil, status: .doing))
    tasks.attach("before", to: mine)
    let groups = [SessionSort.Group(goal: .new("Offline"), picks: [pick("a"), pick("b")]), .init(goal: .task(.init(id: mine, title: "Mine")), picks: [pick("c")]),
                  .init(goal: .finished, picks: [pick("d"), pick("e")])]
    var sorter = SessionSorter(todos: todos, tasks: tasks)
    try sorter.apply(groups) { $0 == ["a", "b"] ? "/code/acme" : nil }
    #expect(sorter.count == 5 && todos.todos.count == 4)
    let offline = try #require(todos.todos.first { $0.text == "Offline" })
    #expect(offline.status == .doing && tasks.info(offline.id).project == "/code/acme")
    #expect(tasks.info(offline.id).sessions == [.init(id: "a", name: "Name a"), .init(id: "b", name: "Name b")])
    #expect(tasks.info(mine).sessions.map(\.id) == ["before", "c"])
    let done = todos.todos.filter { $0.status == .done }
    #expect(done.map(\.text).sorted() == ["Name d", "Name e"] && done.allSatisfy { tasks.info($0.id).doneAt != nil })
    #expect(TaskStore(folder: folder).info.count == tasks.info.count) // on disk too

    let later = try #require(try todos.addTodo("Added since", source: nil))
    tasks.attach("since", to: mine)
    sorter.undo()
    #expect(Set(todos.todos.map(\.id)) == [mine, later])
    #expect(tasks.info(mine).sessions.map(\.id) == ["before", "since"])
    #expect(["a", "b", "c", "d", "e"].allSatisfy { tasks.task(of: $0) == nil })
    #expect(CaptureStore(folder: folder).todos.map(\.id) == todos.todos.map(\.id))
  }

  @Test func aSaveThatFailsStopsAndCanBeUndone() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let todos = CaptureStore(folder: folder), tasks = TaskStore(folder: folder)
    let mine = try #require(try todos.addTodo("Mine", source: nil))
    // The to-do file can't be written any more.
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
    var sorter = SessionSorter(todos: todos, tasks: tasks)
    #expect(throws: (any Error).self) {
      try sorter.apply([.init(goal: .task(.init(id: mine, title: "Mine")), picks: [pick("c")]), .init(goal: .new("New"), picks: [pick("a")])]) { _ in nil }
    }
    #expect(sorter.count == 1 && todos.todos.count == 1 && tasks.task(of: "a") == nil)
    sorter.undo()
    #expect(tasks.info(mine).sessions.isEmpty)
  }
}
