import AppKit
import Carbon
import Combine
import GlanceCore
import SwiftUI

/// Every notification as one card in one place (the replica's `cards.js`): beside the pet while it's on screen, at the top of the
/// screen when it isn't. One at a time; `CardQueue` has the order. It takes the keyboard only when its text field is clicked, and
/// Studio never comes forward by itself. Not here: a secret's approval, which no key or voice may reach, and the Needs you list.
@MainActor
public final class NoticeCards: ObservableObject {
  public static let shared = NoticeCards()
  static let width: CGFloat = 380
  /// Room round the card for its shadow and a meeting's light.
  static let margin: CGFloat = 28

  /// What a press on the card does, and whether it was clicked, typed or said.
  typealias Handler = (CardAct, ChannelBook.Via) -> Void

  private struct Item {
    var face: CardFace
    var notice: Notice?
    /// A message being explained or answered.
    var message: PetMessageModel?
    var draft = ""
    /// The first time it's on screen.
    var cameUp: (() -> Void)?
    var act: Handler
  }

  // The card on screen, for its view.
  @Published private(set) var id: String?
  @Published private(set) var face: CardFace?
  @Published private(set) var message: PetMessageModel?
  @Published private(set) var more = 0
  @Published private(set) var next: String?
  @Published private(set) var canClear = false
  @Published private(set) var isMuted = Prefs.petMuted
  @Published private(set) var focus = 0
  @Published var draft = ""
  @Published var voice = CardVoice()

  /// Studio: the place for a panel of this size beside the pet; nil while the pet is off.
  public var beside: (CGSize) -> NSRect? = { _ in nil }
  /// Studio: the pointer is on the pet.
  public var isOnPet: (NSPoint) -> Bool = { _ in false }
  /// Studio: another panel has the card's place (Needs you, the pet's boxes, what it says).
  public var isCovered: () -> Bool = { false }
  /// Studio: the name of the Claude session in a split.
  public var sessionName: (_ surface: String) -> String? = { _ in nil }
  /// Studio: something came that nobody has to answer; the pet smiles.
  public var onSmallNews: () -> Void = {}
  public weak var dictation: DictationController?

  private var queue = CardQueue()
  private var items: [String: Item] = [:]
  /// A message put off, or whose time ran out: the pet's menu brings it back as it was.
  private var kept: (id: String, item: Item)?
  /// Changes with the card, and with what an open card asks: an answer belongs to the words it was given for.
  private(set) var version = 0
  @Published public private(set) var isVisible = false
  private var panel: GlanceKeyPanel?
  private var screen: NSScreen?
  private var size = CGSize(width: NoticeCards.width, height: 120)
  private var clock: Timer?
  private var watch: AnyCancellable?
  /// A hold on the card itself.
  private weak var holding: PetMessageVoice?
  private var pending: DispatchWorkItem?

  private init() {}

  // MARK: - In and out

  /// Shows it, or puts it in line. The same id again redraws that card; `fresh`: it asks or says something new. `away`: it waits
  /// behind the pet.
  func show(_ id: String, _ face: CardFace, notice: Notice? = nil, fresh: Bool = true, away: Bool = false, cameUp: (() -> Void)? = nil,
            act: @escaping Handler) {
    if !fresh, items[id]?.face == face { return }
    if fresh, self.id == id { startOver() }
    var item = Item(face: face, notice: notice, cameUp: cameUp, act: act)
    if let old = items[id] {
      if fresh { old.message?.close() } else { (item.message, item.draft, item.cameUp) = (old.message, old.draft, old.cameUp) }
    }
    items[id] = item
    change { $0.show(id, level: face.level, waits: face.waits, fresh: fresh, away: away, now: $1) }
  }

  func drop(_ id: String) { change { $0.drop(id, now: $1) } }
  func putAway(_ id: String) { change { $0.putAway(id, now: $1) } }
  func isShown(_ id: String) -> Bool { items[id] != nil }
  func isAway(_ id: String) -> Bool { queue.entries.first { $0.id == id }?.isAway == true }

  /// It couldn't be sent: the words are back, with why.
  func refuse(_ text: String, _ why: String) { (draft, voice.error) = (text, why) }

  func showNext() { change { $0.next(now: $1) } }
  func clear() { change { $0.clear(now: $1) } }

  /// A click on the pet, or an orb: what the card on screen is about, else the cards put away. False when there's neither.
  public func tap() -> Bool {
    if isVisible, face?.open != nil, !isReplying {
      act(.open)
      return true
    }
    // Another panel has its place: they'd come back unseen.
    guard !isAside else { return false }
    var recalled = false
    change { recalled = $0.recall(now: $1) }
    return recalled
  }

  /// A press, a key or an answer said. Not right after the card changed: that one was meant for the last.
  func act(_ act: CardAct, via: ChannelBook.Via = .click) {
    guard let id, isVisible, queue.takesInput(now: Date()), let handler = items[id]?.act else { return }
    if case .text(let words) = act {
      let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { return }
      (draft, voice.error) = ("", nil)
      giveBackKeyboard()
      return handler(.text(text), via)
    }
    handler(act, via)
  }

  // MARK: - The one place anything changes

  private func change(_ edit: (inout CardQueue, Date) -> Void) {
    queue.isBusy = isBusy
    edit(&queue, Date())
    update()
  }

  /// Being answered: nothing takes its place.
  private var isBusy: Bool {
    isReplying || isTyping || !draft.trimmingCharacters(in: .whitespaces).isEmpty || voice.isListening || voice.isTranscribing || voice.heard != nil
      || message?.reply.listening == true || message?.reply.transcribing == true
      // A menu of it is open.
      || RunLoop.main.currentMode == .eventTracking
  }
  private var isReplying: Bool { message.map { $0.step != .arrive } ?? false }
  private var isTyping: Bool { panel?.isKeyWindow == true && (panel?.firstResponder as? NSTextView)?.isEditable == true }

  private func update() {
    let current = queue.current?.id, ids = Set(queue.entries.map(\.id))
    if current != id {
      if let id, items[id] != nil { items[id]?.draft = draft }
      message?.shown(false)
      startOver()
    }
    for (id, item) in items where !ids.contains(id) {
      item.message?.close()
      items[id] = nil
    }
    let item = current.flatMap { items[$0] }
    if current != id || item?.face != face || item?.message !== message {
      let isNew = current != id
      withAnimation(current == nil ? CardMotion.exit : CardMotion.arrival) { (id, face, message) = (current, item?.face, item?.message) }
      watch = message?.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
      if isVisible { message?.shown(true) }
      if isNew { draft = item?.draft ?? "" }
    }
    let waiting = queue.waiting
    if more != waiting.count { more = waiting.count }
    let who = waiting.first.flatMap { items[$0.id]?.face.who }
    if next != who { next = who }
    if canClear != queue.canClear { canClear = queue.canClear }
    OrbAttention.setCards(mood)
    appear()
    updateKeys()
    if id == nil {
      clock?.invalidate()
      clock = nil
    } else if clock == nil {
      clock = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }
  }

  /// The orbs' mode, and so the pet's face: a meeting's pulse stays while its card is put away.
  private var mood: String? {
    let isMeeting = { (id: String) in id.hasPrefix("meeting:") }
    if id.map(isMeeting) ?? queue.entries.contains(where: { isMeeting($0.id) }) { return "meeting" }
    return queue.entries.contains { $0.level == .asks } ? "waiting" : nil
  }

  private func tick() {
    let isReading = isVisible && (isPointed || PetVoice.isSpeaking || dictation?.isHolding == true)
    change { queue, now in
      guard let over = queue.tick(0.5, runs: isVisible && !isReading, now: now), let item = items[over], item.face.explains else { return }
      keep(over)
    }
  }

  /// What was typed or said was for a card that isn't here any more.
  private func startOver() {
    version += 1
    pending?.cancel()
    pending = nil
    if holding != nil || voice.isListening { dictation?.cancel() }
    holding = nil
    draft = ""
    voice = CardVoice()
    if face?.explains == true { PetVoice.stop() }
    giveBackKeyboard()
  }

  // MARK: - The panel

  /// Something may have its place now, or have left it.
  public func refresh() { change { _, _ in } }

  private var isAside: Bool {
    Prefs.holdsPopups || isCovered() || QuickReplyPanel.shared.isShowing || !SecretApprovalCards.shared.queue.isEmpty
  }

  private func appear() {
    let shows = id != nil && !isAside
    if shows, !isVisible {
      isVisible = true
      message?.shown(true)
      let panel = self.panel ?? make()
      self.panel = panel
      if screen == nil { screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main }
      place()
      panel.orderFrontRegardless()
    } else if !shows, isVisible {
      isVisible = false
      message?.shown(false)
      if holding != nil || voice.isListening { dictation?.cancel() }
      if face?.explains == true { PetVoice.stop() }
      if id != nil { panel?.orderOut(nil) } else {
        // It fades first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
          guard let self, !self.isVisible else { return }
          self.panel?.orderOut(nil)
          self.screen = nil
        }
      }
    }
    guard isVisible, let id, let cameUp = items[id]?.cameUp else { return }
    items[id]?.cameUp = nil
    cameUp()
  }

  /// Beside the pet, else top centre under the menu bar.
  public func place() {
    guard isVisible, let panel else { return }
    let area = screen ?? NSScreen.main, frame = area?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let card = beside(size) ?? NudgePlacement.frame(card: size, screen: frame, visible: area?.visibleFrame ?? frame)
    panel.setFrame(card.insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
  }

  private func make() -> GlanceKeyPanel {
    let panel = GlanceKeyPanel(title: "Notification")
    // A button on it leaves the keyboard where it is; its text fields take it.
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior.insert(.stationary)
    panel.onKey = { [weak self] event in
      switch (event.modifierFlags.intersection([.command, .option, .control, .shift]), Int(event.keyCode)) {
      case ([], kVK_Escape), (.command, kVK_ANSI_W): self?.act(.close)
      case (.command, kVK_Return) where self?.isReplying == true: self?.send()
      default: return false
      }
      return true
    }
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.updateKeys() }
      }
    }
    let host = FirstMouseHostingView(rootView: NoticeCardsView(cards: self) { [weak self] size in
      self?.size = CGSize(width: Self.width, height: max(size.height, 1))
      self?.place()
    })
    host.sizingOptions = []
    panel.contentView = host
    return panel
  }

  /// The app in front gets its keyboard back: a panel like this gives it up only by leaving the screen.
  private func giveBackKeyboard() {
    guard let panel, panel.isKeyWindow else { return }
    panel.makeFirstResponder(nil)
    panel.orderOut(nil)
    if isVisible { panel.orderFrontRegardless() }
  }

  func takeKeyboard() {
    guard isVisible, face?.field != nil else { return }
    panel?.makeKey()
    // Once its field is there.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in MainActor.assumeIsolated { self?.focus += 1 } }
  }

  private var isPointed: Bool {
    panel?.frame.insetBy(dx: Self.margin, dy: Self.margin).contains(NSEvent.mouseLocation) == true
  }

  /// The keys shown on the card, from any app. In its text field ⌥ types letters.
  private func updateKeys() {
    CardHotKeys.shared.set(.card, isVisible && !isReplying && !isTyping ? face?.keys : nil) { [weak self] key in
      switch key {
      case .open: self?.act(.open)
      case .reply: self?.act(.reply)
      default: if let index = self?.face?.answers.firstIndex(where: { $0.key == key }) { self?.act(.answer(index)) }
      }
    }
  }

  // MARK: - fn

  /// An fn hold for the card. `anywhere`: also while the user is in another app, for what only the card can answer; any other
  /// card needs the pointer on it or on the pet, or the keyboard, as the user may be dictating into their own app.
  func divert(anywhere: Bool) -> VoiceDivert? {
    guard let id, let face, isVisible, queue.takesInput(now: Date()) else { return nil }
    let pointer = NSEvent.mouseLocation
    guard anywhere ? face.hearsAnywhere : panel?.isKeyWindow == true || isPointed || isOnPet(pointer) else { return nil }
    if face.explains {
      guard let model = answering(id), [.arrive, .explain, .draft].contains(model.step), !model.reply.sending else { return nil }
      let voice = PetMessageVoice(model: model)
      holding = voice
      return voice
    }
    return face.hears ? CardVoiceAnswer(face: face, version: version) : nil
  }

  /// Said, not pressed: two seconds to take it back.
  func answerSoon(_ act: CardAct, heard: String) {
    pending?.cancel()
    voice = CardVoice(heard: heard)
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        self?.voice = CardVoice()
        self?.act(act, via: .voice)
      }
    }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
  }

  func undoVoice() {
    pending?.cancel()
    pending = nil
    voice = CardVoice()
  }

  /// The card's own Hold to talk.
  func press() {
    guard let message, let dictation, isVisible else { return }
    let voice = PetMessageVoice(model: message)
    holding = voice
    dictation.press(for: voice)
  }

  func release() { dictation?.release() }

  // MARK: - Messages

  /// Messages are read aloud when their card comes up: the pet is there to do it.
  var reads: Bool { Prefs.petMessages && beside(size) != nil }

  func mute(_ on: Bool) {
    (Prefs.petMuted, isMuted) = (on, on)
    if on { PetVoice.stop() }
  }

  func send() { if queue.takesInput(now: Date()) { message?.send() } }

  /// Its buttons changed under the pointer.
  func stepChanged() { change { $0.touched(now: $1) } }

  /// The model that explains this message and drafts the answer. Making it runs nothing.
  private func answering(_ id: String) -> PetMessageModel? {
    guard let item = items[id], let notice = item.notice else { return nil }
    if let message = item.message { return message }
    let model = PetMessageModel(notice: notice)
    model.say = { [weak self] in if self?.reads == true, !Prefs.petMuted { PetVoice.say($0) } }
    model.onRead = {
      let hub = NotificationHub.shared
      if let row = hub.book.rows(filter: notice.source, showDone: true).first(where: { $0.id == notice.threadKey }) { hub.markRead(row) }
    }
    model.onDone = { [weak self, weak model] sent in
      guard let self, let model, self.items[id]?.message === model else { return }
      guard sent else { return self.later(id) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
        MainActor.assumeIsolated { if self?.items[id]?.message === model { self?.drop(id) } }
      }
    }
    items[id]?.message = model
    update()
    return model
  }

  /// The card for a notice (`NotificationHub.post`, once the rules let it).
  public func show(_ notice: Notice) {
    let id = Self.id(notice)
    // Being answered: the words so far stay.
    if let message = items[id]?.message, message.step != .arrive { return message.wroteAgain(notice) }
    var surface: String?
    if case .terminal(let split, _) = notice.target { surface = split }
    let face = CardFace.of(notice, session: surface.flatMap(sessionName), canReply: NotificationHub.shared.canReply(notice))
    let isRead = face.explains && reads && !Prefs.petMuted
    show(id, face, notice: notice, cameUp: { [weak self] in
      if isRead { PetVoice.say(PetMessage.line(for: notice, more: 0) + " Want me to explain it?") }
      if face.level == .rest { self?.onSmallNews() }
      NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
        .announcement: "\(face.who): \(face.title ?? face.said ?? "")", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }, act: { [weak self] act, _ in self?.act(act, on: id) })
    if !(isRead && self.id == id) { Self.chime() }
  }

  /// One card per thread. A session waiting for input keeps its own: the turn it finished mustn't take its place.
  private static func id(_ notice: Notice) -> String { (notice.kind == .claudeNeedsInput ? "waiting:" : "notice:") + notice.threadKey }

  static func chime() { if NotificationHub.shared.prefs.sound { MeetingNudger.chime() } }

  private func act(_ act: CardAct, on id: String) {
    guard let item = items[id], let notice = item.notice else { return }
    let hub = NotificationHub.shared
    switch act {
    case .answer(let index):
      guard let actions = notice.actions, actions.indices.contains(index) else { return }
      drop(id)
      hub.act(notice, actionID: actions[index].id)
    case .menu(let action) where action != CardFace.openID:
      drop(id)
      hub.act(notice, actionID: action)
    case .open, .menu:
      drop(id)
      // An automation's question is answered on its run's page.
      if notice.source == .automations, let page = notice.actions?.first { hub.act(notice, actionID: page.id) } else { hub.open(notice) }
    case .reply:
      drop(id)
      hub.reply(notice)
    case .explain: answering(id)?.explain()
    case .close:
      if let message = item.message, message.step == .sent { drop(id) }
      else if let message = item.message { message.later() }
      else if item.face.explains { later(id) }
      else if item.face.isLater { putAway(id) } else { drop(id) }
    case .text, .submit, .row: break
    }
  }

  private func later(_ id: String) {
    keep(id)
    drop(id)
  }

  private func keep(_ id: String) {
    if id == self.id { items[id]?.draft = draft }
    guard let item = items.removeValue(forKey: id) else { return }
    if kept?.item.message !== item.message { kept?.item.message?.close() }
    kept = (id, item)
  }

  /// Who the message put off is from, for the pet's menu.
  public var keptFrom: String? { kept?.item.face.who }

  public func again() {
    guard let (id, item) = kept else { return }
    kept = nil
    items[id] = item
    change { $0.show(id, level: item.face.level, now: $1) }
  }

  /// Read, answered or done somewhere else. A message being answered stays: that was the user's own Explain, or their draft.
  public func settled(_ threadKey: String) {
    if kept?.id == "notice:" + threadKey, kept?.item.message == nil { kept = nil }
    for id in ["notice:" + threadKey, "waiting:" + threadKey] where items[id] != nil && items[id]?.message.map({ $0.step == .arrive }) != false { drop(id) }
  }

  /// The user is looking at this split: what was said about it has been seen, and its dialog is in front of them.
  public func seen(surface: String) {
    for (id, item) in items {
      if case .terminal(surface, _)? = item.notice?.target { drop(id) }
    }
    if items[NeedsYouCards.id(surface)] != nil { putAway(NeedsYouCards.id(surface)) }
  }

  /// A made-up Slack message, for the Develop menu.
  public func showTest() {
    let id = "glance-test-\(UUID().uuidString)"
    let notice = Notice(id: id, source: .slack, kind: .slackDM, title: "Riya Sen", place: "DM",
                        preview: "Could you look at the retry change before standup? I left two notes on the backoff.", date: Date(),
                        threadKey: id, target: .slack(team: "glance-test", notificationID: nil, channel: nil), people: ["Riya Sen"],
                        meta: ["test": "1"])
    NotificationHub.shared.add(notice)
    show(notice)
  }
}
