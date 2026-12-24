import Combine
import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

@MainActor @Suite struct TaskStoreTests {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("task-store-\(UUID().uuidString)")
  var file: URL { folder.appendingPathComponent("tasks.json") }
  func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }
  func todo(_ id: UUID, done: Bool = false) -> Captures.Todo { Captures.Todo(id: id, text: "t", status: done ? .done : .todo) }

  @Test func aSessionIsOnOneTaskAndIsSaved() {
    let a = UUID(), b = UUID(), store = TaskStore(folder: folder)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    store.attach("s", to: a); store.attach("s", to: a); store.setProject("/p", for: a)
    #expect(store.info(a).sessions.map(\.id) == ["s"])
    store.attach("s", to: b)
    #expect(store.info(a).sessions.isEmpty && store.task(of: "s") == b)
    let again = TaskStore(folder: folder)
    #expect(again.info == store.info && again.info(a).project == "/p")
  }

  @Test func theTicketIsSavedAndAnOlderFileHasNone() throws {
    let a = UUID(), store = TaskStore(folder: folder)
    store.setTicket("jira:ENG-12", for: a)
    #expect(TaskStore(folder: folder).info(a).ticket == "jira:ENG-12")
    try Data(#"{"\#(a.uuidString)":{"sessions":[],"project":"/p"}}"#.utf8).write(to: file)
    let old = TaskStore(folder: folder)
    #expect(old.isReadable && old.info(a).project == "/p" && old.info(a).ticket == nil)
  }

  @Test func clearCarriesTheTaskOver() {
    let a = UUID(), store = TaskStore(folder: folder)
    store.attach("old", to: a)
    store.carry(from: "old", to: "new"); store.carry(from: "stranger", to: "other")
    #expect(store.info(a).sessions.map(\.id) == ["old", "new"] && store.task(of: "other") == nil)
  }

  @Test func doneAtFollowsTheTodo() {
    let a = UUID(), old = UUID(), plain = UUID(), store = TaskStore(folder: folder)
    store.attach("s", to: old)
    store.todosChanged([todo(a), todo(old, done: true), todo(plain, done: true)], now: at(10))
    // Done before this run: the first time it's seen, and nothing for one no session can bring back.
    #expect(store.info(old).doneAt == at(10) && store.info[plain.uuidString] == nil && store.info(a).doneAt == nil)
    store.todosChanged([todo(a, done: true), todo(old, done: true), todo(plain, done: true)], now: at(20))
    #expect(store.info(a).doneAt == at(20) && store.info(old).doneAt == at(10))
    store.todosChanged([todo(a), todo(old, done: true)], now: at(30))
    #expect(store.info(a).doneAt == nil)
  }

  @Test func aSessionPutOnATaskMadeDoneNeedsMarking() {
    // Done on a session without a task: the to-do arrives done before the session is on it.
    let a = UUID(), store = TaskStore(folder: folder)
    store.todosChanged([], now: at(1))
    store.todosChanged([todo(a, done: true)], now: at(10))
    store.attach("s", to: a); store.markDone(a, at: at(11))
    #expect(store.info(a).doneAt == at(11) && store.task(of: "s") == a)
  }

  @Test func tickedAgainAfterNewWorkIsDoneFromThen() {
    let a = UUID(), store = TaskStore(folder: folder)
    store.attach("s", to: a)
    store.todosChanged([todo(a)], now: at(1))
    store.todosChanged([todo(a, done: true)], now: at(10))
    store.markDone(a, at: at(50))
    #expect(store.info(a).doneAt == at(50))
    store.todosChanged([todo(a, done: true)], now: at(60))
    #expect(store.info(a).doneAt == at(50) && TaskStore(folder: folder).info(a).doneAt == at(50))
  }

  @Test func onlyATodoDeletedHereTakesItsEntryAlong() {
    let a = UUID(), missing = UUID(), store = TaskStore(folder: folder)
    store.attach("s", to: a); store.attach("m", to: missing)
    store.todosChanged([todo(a)], now: at(1))
    #expect(store.task(of: "m") == missing)
    store.todosChanged([], now: at(2))
    #expect(store.task(of: "s") == nil && store.task(of: "m") == missing)
  }

  @Test func aFileThatDoesNotDecodeIsNeverWrittenOver() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: file)
    let store = TaskStore(folder: folder)
    store.attach("s", to: UUID())
    #expect(!store.isReadable && store.task(of: "s") != nil)
    #expect(try String(contentsOf: file, encoding: .utf8) == "not json")
  }

  /// `@Published` sends the new to-dos before they are stored: the sent ones count.
  @Test func followsAPublisher() {
    let a = UUID(), store = TaskStore(folder: folder), subject = CurrentValueSubject<[Captures.Todo], Never>([todo(a)])
    store.follow(subject)
    subject.send([todo(a, done: true)])
    #expect(store.info(a).doneAt != nil)
  }
}
