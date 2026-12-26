import Combine
import Foundation
import GlanceCore

/// One message on its card (spec 2026-12-23-tasks-board-design.md §6): it arrives, is explained on a yes, answered, and
/// sent after a yes to exactly the words on screen. Claude runs only after Explain. Every send goes through `send()` here,
/// which hands on `reply.draft` as it is.
@MainActor
public final class PetMessageModel: ObservableObject {
  /// The one message this card is about: what is explained, looked up and answered. Another message is another model.
  public var notice: Notice { reply.notice }
  /// Who the answer goes to, or where when nobody is named.
  public var who: String { notice.people.first ?? (notice.source == .github ? notice.place : nil) ?? notice.title }
  /// The thread, the draft, Claude's runs and the send.
  public let reply: QuickReplyModel
  @Published public private(set) var step = PetMessage.Step.arrive
  @Published public private(set) var line: String
  /// Claude's explanation.
  @Published public private(set) var about = ""
  /// One quiet line under the draft or the question.
  @Published public private(set) var note: String?
  /// "Send it" was heard; it goes in a moment unless undone.
  @Published public private(set) var sendingSoon = false
  /// More of the draft than the card can show: a spoken yes doesn't count.
  public var hidesText = false
  /// "Shall I send it?" was the last thing said about this very draft.
  public private(set) var asked = false

  /// The card is on screen: a run that ends out of sight says and asks nothing.
  public private(set) var isShown = true
  /// What came while this was being answered.
  private var newer: String?

  /// Says a line in Glance Voice, or nothing when muted: the words are on screen either way.
  public var say: (String) -> Void = { _ in }
  /// The user asked for it: the message is read.
  public var onRead: () -> Void = {}
  /// The card is done with this message: sent, or kept for later.
  public var onDone: (_ sent: Bool) -> Void = { _ in }

  private let undoFor: TimeInterval
  private var soon: DispatchWorkItem?
  /// What was on screen when the hold began: the words said belong to it.
  private var hold: (step: PetMessage.Step, draft: String)?
  private var watch: AnyCancellable?

  public convenience init(notice: Notice, more: Int = 0) {
    self.init(notice: notice, more: more, outside: .live)
  }

  init(notice: Notice, more: Int = 0, undoFor: TimeInterval = 2, outside: QuickReplyModel.Outside) {
    self.undoFor = undoFor
    line = PetMessage.line(for: notice, more: more)
    reply = QuickReplyModel(notice: notice, toolless: true, outside: outside)
    watch = reply.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    reply.onAnswer = { [weak self] in self?.answered($0, $1) }
    reply.onSendEnded = { [weak self] in self?.sendEnded($0) }
  }

  /// How many wait behind it.
  public func waiting(_ more: Int) { line = PetMessage.line(for: notice, more: more) }

  private func speak(_ text: String) { if isShown { say(text) } }

  // MARK: Steps

  public func explain() {
    guard step == .arrive else { return }
    step = .thinking
    note = nil
    onRead()
    // GitHub's thread takes a second. Slack's takes a Claude run: the explanation is made from what Glance caught, and
    // the thread comes along for the draft and the send.
    if notice.source == .github { reply.onLoaded = { [weak self] in self?.runExplain() } }
    reply.load()
    if notice.source != .github || !reply.loading { runExplain() }
  }

  private func runExplain() {
    guard step == .thinking, reply.aiRunning == nil, about.isEmpty else { return }
    reply.onLoaded = nil
    reply.run(.explain)
  }

  private func answered(_ action: QuickReply.Action, _ worked: Bool) {
    guard step == .thinking else { return }
    if action == .explain {
      about = worked ? reply.aiText : ""
      note = worked ? wroteAgain() : reply.aiError
      step = .explain
      if !about.isEmpty { speak(about + " What should I say back?") }
    } else if worked {
      show(first: before.isEmpty)
    } else {
      step = before.isEmpty ? .explain : .draft
      note = reply.aiError
    }
  }

  /// The draft before the run that changes it.
  private var before = ""

  private func compose(_ words: String) {
    guard !reply.sending else { return }
    before = reply.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    asked = false
    note = nil
    step = .thinking
    reply.refine(words)
  }

  private func show(first: Bool) {
    step = .draft
    if let why = reply.cannotSend {
      note = why
      return
    }
    if let again = wroteAgain() {
      note = again
      return
    }
    guard isShown else { return }
    asked = true
    note = first ? "Shall I send it?" : "I changed it. Shall I send it now?"
    speak(first ? "Here's your reply. Shall I send it?" : "I changed it. Shall I send it now?")
  }

  /// Typed in the answer field.
  public func typed(_ text: String) {
    guard step == .explain, case .words(let words) = PetMessage.meaning(text, step: .explain, asked: false) else {
      if step == .explain, !text.trimmingCharacters(in: .whitespaces).isEmpty { later() }
      return
    }
    clearVoiceError()
    compose(words)
  }

  /// Changed by hand: a new yes is needed.
  public func edited(_ text: String) {
    guard step == .draft, text != reply.draft else { return }
    cancelSoon()
    clearVoiceError()
    reply.draft = text
    asked = false
    note = reply.cannotSend
  }

  /// Not while it sends: the user has to see whether it went.
  public func later() {
    cancelSoon()
    guard step != .sent, !reply.sending else { return }
    onDone(false)
  }

  // MARK: Sending

  /// The Send button and ⌘↩: at once.
  public func send() {
    cancelSoon()
    guard step == .draft, reply.canSend, reply.cannotSend == nil else { return }
    clearVoiceError()
    asked = false
    note = nil
    reply.send()
  }

  private func sendEnded(_ result: QuickReplyModel.SendResult) {
    switch result {
    case .sent:
      step = .sent
      speak("Sent.")
      onDone(true)
    case .failed(let why):
      note = why
      speak(reply.maybeSent ? "I'm not sure that went. Please check." : "That didn't send.")
    }
  }

  private func sendSoon() {
    if let why = reply.cannotSend { return remark(why) }
    guard reply.canSend else { return }
    if reply.maybeSent { return remark("It may have been sent already. Check first, then press Send to try again.") }
    if hidesText { return remark("There's more of it than you can see. Read it all, then press Send.") }
    note = nil
    sendingSoon = true
    let draft = reply.draft
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.sendingSoon, self.reply.draft == draft else { return }
        self.send()
      }
    }
    soon = work
    DispatchQueue.main.asyncAfter(deadline: .now() + undoFor, execute: work)
  }

  /// Undo, an edit, a new hold, or the card going away.
  public func cancelSoon() {
    soon?.cancel()
    soon = nil
    if sendingSoon { (sendingSoon, asked) = (false, false) }
  }

  private func remark(_ text: String) {
    asked = false
    note = text
    speak(text)
  }

  /// The card came on screen, or left it: an earlier "Shall I send it?" no longer counts.
  public func shown(_ on: Bool) {
    isShown = on
    cancelSoon()
    asked = false
    if step == .draft, note?.hasSuffix("?") == true { note = nil }
  }

  /// More came in this thread while this one is being answered.
  public func wroteAgain(_ notice: Notice) {
    cancelSoon()
    clearVoiceError()
    asked = false
    newer = "\(notice.people.first ?? notice.title) wrote again: “\(notice.preview)”"
    if step != .thinking { note = wroteAgain() }
  }

  /// Said once.
  private func wroteAgain() -> String? {
    defer { newer = nil }
    return newer.map { "\($0) Read it before you send." }
  }

  /// What went wrong with an earlier hold must not hide what happened since.
  private func clearVoiceError() { if reply.voiceError != nil { reply.voiceFailed("") } }

  public func close() {
    cancelSoon()
    reply.cancel()
  }

  // MARK: The user's voice

  func holdBegan() {
    cancelSoon()
    hold = (step, reply.draft)
    reply.voiceBegan()
  }

  func heard(_ text: String) {
    reply.voiceFailed("")
    let began = hold
    hold = nil
    guard let began, began.step == step, began.draft == reply.draft, !reply.sending else {
      if step == .draft { remark("That changed while you were talking. Say it again.") }
      return
    }
    switch PetMessage.meaning(text, step: step, asked: asked) {
    case .explain: explain()
    case .later: later()
    case .send: sendSoon()
    case .hold: remark("Okay, I won't send it.")
    case .again: remark("Say \u{201C}send it\u{201D}, or tell me what to change.")
    case .words(let words): compose(words)
    case .unclear: note = step == .arrive ? "Say yes, or later." : "I didn't catch that."
    }
  }
}

/// What the pet says, in its own Glance Voice: it takes its turn with Glance's other voices, and is quiet in meetings and Do not disturb.
@MainActor
public enum PetVoice {
  private static let owner = "pet"

  public static func say(_ text: String) { say(text) { _ in } }

  /// True once it has said it all.
  static func say(_ text: String) async -> Bool {
    await withCheckedContinuation { spoken in say(text) { spoken.resume(returning: $0) } }
  }

  /// The next thing it says, made while it still says this one.
  static func ready(_ text: String) { KokoroVoice.shared.ready(text, voice: Prefs.petVoice.id) }

  private static var isHeld = false

  /// While the pet shows, its hearing and its voice stay loaded (about 200 MB): macOS forgets how it prepared them a minute or two
  /// after they were freed, and then the first words take 10 s to make out and 7 s to say.
  public static func hold(_ on: Bool) {
    guard on != isHeld else { return }
    isHeld = on
    KokoroVoice.shared.hold(on)
    if on { CardVoiceAnswer.release.begin() } else { CardVoiceAnswer.release.end() }
    if on, MeetingSpeechModels.isDownloaded { Task { try? await MeetingSpeechModels.shared.loadTranscription() } }
  }

  private static func say(_ text: String, done: @escaping (Bool) -> Void) {
    SpeechQueue.shared.stop(owner: owner)
    SpeechQueue.shared.say(text, interrupt: false, owner: owner, pet: (Prefs.petVoice.id, Prefs.petPitch), done: done)
  }

  /// The mouth for what Glance is saying; nil while it says nothing.
  public static var mouth: CGSize? { SpeechQueue.shared.mouth }

  public static func stop() {
    KokoroVoice.shared.forget()
    SpeechQueue.shared.stop(owner: owner)
  }
  public static var isSpeaking: Bool { SpeechQueue.shared.isSpeaking }
}

/// An fn hold, or the card's Hold to talk, answering the pet's message.
@MainActor
public final class PetMessageVoice: VoiceDivert {
  private weak var model: PetMessageModel?
  private var ended = false

  public init(model: PetMessageModel) {
    self.model = model
    CardVoiceAnswer.release.begin()
  }

  /// Pauses Glance's own reading while the microphone is open, and lets it go on after. Set by the app.
  public static var pauseReading: (Bool) -> Void = { _ in }

  /// Everything Glance says stops first: the pet's own "send it" must never be what the microphone hears.
  public func armed() {
    model?.cancelSoon()
    SpeechQueue.shared.stopAll()
    Self.pauseReading(true)
  }

  public func began() { model?.holdBegan() }
  public func heard(_ partial: String) { model?.reply.voiceHeard(partial) }
  public func transcribing() { model?.reply.voiceTranscribing() }

  public func finished(_ text: String) {
    stop()
    model?.heard(text)
  }

  public func failed(_ message: String) {
    stop()
    model?.reply.voiceFailed(message)
  }

  private func stop() {
    guard !ended else { return }
    ended = true
    Self.pauseReading(false)
    CardVoiceAnswer.release.end()
  }
}
