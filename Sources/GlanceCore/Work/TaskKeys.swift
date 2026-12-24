import Foundation

/// The tasks board's keyboard: the board's keys, plus d (done), m (the Map) and a fifth lane that 5 folds and opens.
public enum TaskKeys {
  public enum Command: Equatable, Sendable {
    case move(BoardKeys.Action)
    case open, leave, startReply, done, toggleDone, map, close
  }

  /// What a key does, or nil to leave it to whoever has the keyboard. As on the sessions board, no key answers a prompt.
  public static func command(characters: String?, keyCode: UInt16, in context: BoardKeys.Context) -> Command? {
    // The peek's field is always there, so Esc in it is the board's whether or not a key opened it.
    if context.boardIsKey, context.plain, context.focus == .replyBox, keyCode == 53 { return .close }
    if context.boardIsKey, context.plain, context.focus == .page, !context.replyOpen {
      switch characters {
      case "d": return .done
      case "o": return .leave
      case "m": return .map
      case "5": return .toggleDone
      default: if keyCode == 53 { return .close }
      }
    }
    return switch BoardKeys.command(characters: characters, keyCode: keyCode, in: context) {
    case .move(let action): .move(action)
    case .open: .open
    case .startReply: .startReply
    case .closeReply: .close
    case nil: nil
    }
  }

  /// Every card a key can reach, in board order; Done only while it's open.
  public static func order(_ cards: [TaskCard], doneOpen: Bool, finishedOpen: Bool = false) -> [TaskCard] {
    TaskLane.allCases.filter { $0 != .done || doneOpen }.flatMap { TaskBoard.ordered(cards, in: $0) }.filter { finishedOpen || !$0.isFinished }
  }

  public static func selection(for action: BoardKeys.Action, current: String?, cards: [TaskCard], doneOpen: Bool, finishedOpen: Bool = false,
                               peeking: Bool = false) -> String? {
    // Beside a peek the Inbox is folded, and a task with no session has nothing to show there.
    let cards = peeking ? cards.filter { $0.top != nil } : cards
    let order = order(cards, doneOpen: doneOpen, finishedOpen: finishedOpen).map(\.id)
    let index = current.flatMap(order.firstIndex(of:))
    switch action {
    case .next: return index.map { order[min($0 + 1, order.count - 1)] } ?? order.first
    case .previous: return index.map { order[max($0 - 1, 0)] } ?? order.first
    case .nextNeedingYou:
      let needs = TaskBoard.ordered(cards, in: .needsYou).map(\.id)
      guard !needs.isEmpty else { return current }
      return current.flatMap(needs.firstIndex(of:)).map { needs[($0 + 1) % needs.count] } ?? needs[0]
    case .lane(let lane):
      guard TaskLane.allCases.indices.contains(lane) else { return current }
      return TaskBoard.ordered(cards, in: TaskLane.allCases[lane]).first { finishedOpen || !$0.isFinished }?.id ?? current
    }
  }

  /// A prompt can take the peek's field away in the middle of a word: the letters after it aren't commands. `sinceLastKey`:
  /// seconds since the last one typed there, or since the last that followed it. Esc always gets through.
  public static func isStillTyping(keyCode: UInt16, sinceLastKey: TimeInterval?) -> Bool {
    keyCode != 53 && (sinceLastKey ?? .infinity) < 1
  }

  public enum Closing: Equatable, Sendable { case start, field, asking, peek }

  /// What Esc closes: one thing at a time.
  public static func closing(starting: Bool, field: Bool, asking: Bool = false, peeking: Bool) -> Closing? {
    starting ? .start : field ? .field : asking ? .asking : peeking ? .peek : nil
  }
}
