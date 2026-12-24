import Combine
import Foundation
import GlanceCore

/// Tickets' two cards of the day (spec 2026-10-09-tickets-design.md, "Morning card and check-in"): the top 3 with Claude's
/// reasons, and the check-in with the tickets touched today, each with the status Glance suggests. Rows show the ticket as it is
/// now: one that moved says so.
@MainActor
public final class TicketsCard {
  public static let shared = TicketsCard()
  private static let id = "tickets"

  public var onSeeAll: (() -> Void)?
  public var onOpen: ((Ticket) -> Void)?
  /// Start on a to-do ticket (moves it into progress).
  public var onStart: ((Ticket) -> Void)?
  /// A check-in row's Move (and Apply all, once per row).
  public var onMove: ((Ticket, Ticket.Transition) -> Void)?
  /// Work on this: a terminal tab with Claude on the ticket.
  public var onWorkOn: ((Ticket) -> Void)?

  private enum Content {
    case morning(top: [TicketRanking.Ranked], summary: String, updating: Bool)
    case checkIn([TicketCheckIn.Row])
  }
  private var content: Content?
  private var came = Date()
  private var watch: AnyCancellable?

  private init() {}

  /// The top 3 and the summary; `updating` while a fresh rank is on its way (the card then redraws in place).
  public func showMorning(top: [TicketRanking.Ranked], summary: String, updating: Bool) {
    // The new rank changes the card on screen; closed meanwhile, it stays closed.
    if !updating, case .morning? = content, came.timeIntervalSinceNow > -600, !NoticeCards.shared.isShown(Self.id) { return }
    show(.morning(top: top, summary: summary, updating: updating), isNew: updating)
  }

  public func showCheckIn(_ rows: [TicketCheckIn.Row]) {
    if !rows.isEmpty { show(.checkIn(rows), isNew: true) }
  }

  public func hide() {
    watch = nil
    NoticeCards.shared.drop(Self.id)
  }

  private func show(_ content: Content, isNew: Bool) {
    self.content = content
    if isNew || !NoticeCards.shared.isShown(Self.id) { came = Date() }
    draw(isNew: isNew)
    // After the change: the service says it before.
    watch = TicketService.shared.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in
      MainActor.assumeIsolated { if NoticeCards.shared.isShown(Self.id) { self?.draw(isNew: false) } }
    }
  }

  private func draw(isNew: Bool) {
    guard let content else { return }
    var face = CardFace(mark: .icon(.checklist), who: "Tickets", status: .age(came))
    face.waits = true
    switch content {
    case .morning(let top, let summary, let updating):
      (face.title, face.body) = ("Your top \(top.count) today", summary.isEmpty ? nil : summary)
      face.session = updating ? "Updating…" : nil
      face.open = .init("See all", .checklist)
      face.rows = top.map { item in
        let ticket = live(item.ticket)
        return .init(id: ticket.id, key: ticket.key, title: ticket.title, detail: item.reason ?? ticket.status,
                     act: isMoving(ticket) ? .moving : .button(action(ticket)))
      }
    case .checkIn(let rows):
      (face.title, face.body) = ("You touched \(rows.count) ticket\(rows.count == 1 ? "" : "s") today", "Check their statuses before you stop.")
      face.rows = rows.map { row in
        let ticket = live(row.ticket)
        let act: CardFace.Row.Act = if isMoving(ticket) { .moving }
          else if let move = row.transition { ticket.statusCategory == move.category ? .done(move.name) : .button("Move to \(move.name)") }
          else if ticket.transitions.isEmpty { .button("Open") }
          else { .choose(ticket.transitions.map { .init(id: $0.id, title: "Move to \($0.name)") }) }
        return .init(id: ticket.id, key: ticket.key, title: ticket.title,
                     detail: row.suggestion.map { "\(ticket.status) · \($0.evidence)" } ?? ticket.status, act: act)
      }
      face.answers = pending(rows).isEmpty ? [.init("Not now")] : [.init("Apply all"), .init("Not now")]
      face.hasMain = face.answers.count > 1
    }
    NoticeCards.shared.show(Self.id, face, fresh: isNew) { [weak self] act, _ in self?.act(act) }
  }

  private func live(_ ticket: Ticket) -> Ticket { TicketService.shared.book.ticket(ticket.id) ?? ticket }
  private func isMoving(_ ticket: Ticket) -> Bool { TicketService.shared.moving.contains(ticket.id) }
  /// The rows whose suggested move hasn't been made.
  private func pending(_ rows: [TicketCheckIn.Row]) -> [TicketCheckIn.Row] {
    rows.filter { row in row.transition.map { live(row.ticket).statusCategory != $0.category } ?? false }
  }

  private func action(_ ticket: Ticket) -> String {
    if onStart != nil, ticket.statusCategory == .todo { return "Start" }
    return onWorkOn != nil && ticket.statusCategory == .inProgress ? "Work on this" : "Open"
  }

  private func act(_ act: CardAct) {
    guard let content else { return }
    switch (act, content) {
    case (.open, _):
      hide()
      onSeeAll?()
    case (.row(let id, _), .morning(let top, _, _)):
      guard let ticket = top.first(where: { $0.id == id }).map({ live($0.ticket) }) else { return }
      switch action(ticket) {
      case "Start": onStart?(ticket)
      case "Work on this":
        hide()
        onWorkOn?(ticket)
      default:
        hide()
        onOpen?(ticket)
      }
    case (.row(let id, let choice), .checkIn(let rows)):
      guard let row = rows.first(where: { $0.id == id }) else { return }
      let ticket = live(row.ticket)
      if let move = choice.map({ id in ticket.transitions.first { $0.id == id } }) ?? row.transition { onMove?(ticket, move) } else {
        hide()
        onOpen?(ticket)
      }
    case (.answer(0), .checkIn(let rows)) where !pending(rows).isEmpty:
      for row in pending(rows) { if let move = row.transition { onMove?(live(row.ticket), move) } }
    case (.answer, _), (.close, _): hide()
    default: break
    }
  }
}
