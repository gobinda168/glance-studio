import AppKit
import GlanceCore

/// An fn hold answering the card on screen: it shows Listening… and the words, then "Heard: … · Undo" for 2 s, then the answer
/// goes. Parakeet is freed after 3 idle minutes unless a meeting is being transcribed.
@MainActor
final class CardVoiceAnswer: VoiceDivert {
  private let face: CardFace
  /// The card, and what it asked, when the hold began (`NoticeCards.version`).
  private let version: Int
  /// `release.end()` runs once per hold, though `finished` can fall through to `failed`.
  private var ended = false
  static let release = IdleRelease(after: .seconds(180)) {
    guard !MeetingRecorder.shared.isBusy else { return }
    await MeetingSpeechModels.shared.releaseTranscription()
  }

  init(face: CardFace, version: Int) {
    (self.face, self.version) = (face, version)
    Self.release.begin()
  }

  private var cards: NoticeCards { .shared }
  private var isCurrent: Bool { cards.version == version }

  func began() {
    // A new hold takes back an answer still in its Undo window.
    cards.undoVoice()
    cards.voice = CardVoice(isListening: true)
    OrbChannelHub.shared.listening = true
  }

  func heard(_ partial: String) { if isCurrent { cards.voice.partial = partial } }

  func transcribing() {
    if isCurrent { cards.voice = CardVoice(isTranscribing: true) }
    OrbChannelHub.shared.listening = false
  }

  func finished(_ text: String) {
    stop()
    // Answered meanwhile, or another card is up: these words weren't for it.
    guard isCurrent else { return cards.voice = CardVoice(error: "That wasn't sent: the card changed.") }
    switch face.heard(text) {
    case .answer(let index): cards.answerSoon(.answer(index), heard: face.answers[index].title)
    case .text(let words): cards.answerSoon(.text(words), heard: words)
    case .unclear(let why): cards.voice = CardVoice(error: why)
    }
  }

  func failed(_ message: String) {
    stop()
    if isCurrent { cards.voice = CardVoice(error: message.isEmpty ? nil : message) }
  }

  private func stop() {
    OrbChannelHub.shared.listening = false
    guard !ended else { return }
    ended = true
    Self.release.end()
  }
}

/// An fn hold for the orb assistant, or the pet listening in a chat: the orb shows listening, then the words are sent. The
/// pet answers itself; without it the answer comes in Glance's card from the orb, with the question above it.
@MainActor
public final class AssistantVoice: VoiceDivert {
  private let pet: PetTalk?
  /// `release.end()` runs once per hold, though `finished` can fall through to `failed`.
  private var ended = false

  public init(pet: PetTalk?) {
    self.pet = pet
    CardVoiceAnswer.release.begin()
  }

  public func began() {
    OrbChannelHub.shared.listening = true
    pet?.began()
  }

  public func heard(_ partial: String) { pet?.heard(partial) }

  public func transcribing() {
    OrbChannelHub.shared.listening = false
    pet?.transcribing()
  }

  public func finished(_ text: String) {
    stop()
    if let pet { pet.finished(text) } else { OrbAssistant.shared.send(text) }
  }

  public func failed(_ message: String) {
    stop()
    if let pet { return pet.failed(message) }
    guard !message.isEmpty else { return }
    NotificationHub.shared.post(ChannelNotices.message(
      id: "orb-" + UUID().uuidString, label: "Glance", surface: nil, cwd: nil,
      title: "Glance couldn't hear you: \(message)", body: nil, date: Date()))
  }

  private func stop() {
    OrbChannelHub.shared.listening = false
    guard !ended else { return }
    ended = true
    CardVoiceAnswer.release.end()
  }
}

extension OrbChannelHub {
  /// The assistant is on and this hold is for it: the pointer is on an orb or its key is held with fn.
  private var assistantHold: Bool {
    guard Prefs.orbAssistantEnabled else { return false }
    let pointer = NSEvent.mouseLocation
    let onOrb = OrbAttention.visibleOrbFrames.contains { $0.insetBy(dx: -8, dy: -8).contains(pointer) }
    return onOrb || assistantKey
  }

  private var assistantKey: Bool {
    Prefs.orbAssistantEnabled
      && NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(Prefs.orbAssistantFlag)
  }

  /// The divert for an fn hold, or nil for plain dictation: the quick-reply panel's text box, then the card with the pointer on
  /// it, the orb assistant when the pointer is on an orb or its key is held with fn, else a card only Glance can answer.
  public func voiceDivert() -> VoiceDivert? {
    // The quick-reply panel has the keyboard: the hold dictates into its composer, unless the pointer is on an orb or
    // the assistant's key is held (that hold is for the assistant).
    if let reply = QuickReplyPanel.shared.voiceDivert(), !assistantHold { return reply }
    let cards = NoticeCards.shared
    if !assistantKey, let card = cards.divert(anywhere: false) { return card }
    guard running else { return nil }
    // The assistant waits on its own Allow / Deny card: the hold answers that.
    if OrbAssistant.shared.working, cards.face?.keys.contains(.allow) == true, let card = cards.divert(anywhere: true) { return card }
    return assistantHold ? AssistantVoice(pet: petTalk) : cards.divert(anywhere: true)
  }
}
