import Foundation

/// Which notification is the one card on screen (the replica's `cards.js`): one at a time, the rest in line. The kind only
/// sets the order. Pure: `NoticeCards` feeds it arrivals, clicks and the clock.
public struct CardQueue: Equatable, Sendable {
  public enum Level: Int, Comparable, Sendable {
    /// A meeting starting, or a call: ahead of an unanswered question, which then comes back.
    case now = 1
    /// Input required: stays until it's answered.
    case asks
    /// Someone wrote.
    case wrote
    case rest

    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
  }

  public struct Entry: Equatable, Identifiable, Sendable {
    public let id: String
    public fileprivate(set) var level: Level
    /// Someone waits for the answer, so it doesn't leave by itself.
    public fileprivate(set) var waits: Bool
    /// Out of the way, still waiting: a click on the pet brings it back.
    public fileprivate(set) var isAway: Bool
    fileprivate var round: Int
    fileprivate var seq: Int
    fileprivate var arrived: Date
    fileprivate var left: TimeInterval

    /// How long it shows; nil when it stays.
    public var life: TimeInterval? { level <= .asks || waits ? nil : level == .wrote ? 20 : 8 }
  }

  /// A press this soon after a card came up was meant for the one before it.
  public static let guardTime: TimeInterval = 0.45

  public private(set) var entries: [Entry] = []
  private var currentID: String?
  /// It's being answered (words typed, a reply under way): nothing takes its place. Off again with the next card.
  public var isBusy = false
  private var changed = Date.distantPast
  private var serial = 0

  public init() {}

  public var current: Entry? { entry(currentID) }
  /// Behind the current one, in the order they'll show.
  public var waiting: [Entry] { line.filter { $0.id != currentID } }
  /// Something would go with "Clear all", and it isn't the only card.
  public var canClear: Bool { entries.count > 1 && entries.contains { $0.life != nil } }
  public func takesInput(now: Date) -> Bool { now.timeIntervalSince(changed) >= Self.guardTime }

  /// Shows it, or puts it in line. The same id again changes that card where it is; `fresh` when there's something new to
  /// read on it, which also brings it back if it was put away. `away`: it waits behind the pet from the start.
  public mutating func show(_ id: String, level: Level, waits: Bool = false, fresh: Bool = true, away: Bool = false,
                            now: Date) {
    serial += 1
    var entry = Entry(id: id, level: level, waits: waits, isAway: away, round: current?.round ?? 0, seq: serial, arrived: now, left: 0)
    entry.left = entry.life ?? 0
    if let index = entries.firstIndex(where: { $0.id == id }) {
      let old = entries[index]
      (entry.round, entry.seq) = (old.round, old.seq)
      if !fresh { (entry.isAway, entry.arrived, entry.left) = (old.isAway, old.arrived, min(old.left, entry.left)) }
      // Its life is new when it has one only now (a question answered elsewhere).
      if !fresh, old.life == nil { entry.left = entry.life ?? 0 }
      entries[index] = entry
      if fresh, currentID == id { changed = now }
    } else {
      entries.append(entry)
    }
    pick(now)
  }

  public mutating func drop(_ id: String, now: Date) {
    entries.removeAll { $0.id == id }
    pick(now)
  }

  public mutating func putAway(_ id: String, now: Date) {
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
    entries[index].isAway = true
    pick(now)
  }

  /// Brings back what was put away; false when nothing was.
  public mutating func recall(now: Date) -> Bool {
    guard entries.contains(where: \.isAway) else { return false }
    for index in entries.indices where entries[index].isAway { (entries[index].isAway, entries[index].round) = (false, 0) }
    pick(now)
    return true
  }

  /// "+N more": the current one goes behind the rest.
  public mutating func next(now: Date) {
    guard let index = entries.firstIndex(where: { $0.id == currentID }) else { return }
    entries[index].round += 1
    isBusy = false
    pick(now)
  }

  /// "Clear all": what waits for an answer stays.
  public mutating func clear(now: Date) {
    entries.removeAll { $0.life != nil && !($0.id == currentID && isBusy) }
    pick(now)
  }

  /// The card changed under the pointer (the next step of a reply).
  public mutating func touched(now: Date) { changed = now }

  /// `seconds` went by. `runs`: the current card is on screen and nobody is reading it. Returns the one whose time was up.
  public mutating func tick(_ seconds: TimeInterval, runs: Bool, now: Date) -> String? {
    // One that waited this long unseen is only in the inbox.
    entries.removeAll { $0.life != nil && $0.id != currentID && now.timeIntervalSince($0.arrived) > NudgeRules.staleAfter }
    var over: String?
    if runs, !isBusy, let index = entries.firstIndex(where: { $0.id == currentID }), entries[index].life != nil {
      entries[index].left -= seconds
      if entries[index].left <= 0 { over = entries.remove(at: index).id }
    }
    pick(now)
    return over
  }

  private func entry(_ id: String?) -> Entry? { entries.first { $0.id == id } }

  private var line: [Entry] {
    entries.filter { !$0.isAway }.sorted { ($0.round, $0.level.rawValue, $0.seq) < ($1.round, $1.level.rawValue, $1.seq) }
  }

  private mutating func pick(_ now: Date) {
    if isBusy, let current, !current.isAway { return }
    let next = line.first?.id
    guard next != currentID else { return }
    (currentID, isBusy, changed) = (next, false, now)
  }
}
