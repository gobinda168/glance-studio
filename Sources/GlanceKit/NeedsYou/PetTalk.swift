import Combine
import Foundation
import GlanceCore

/// Talking with the pet (spec 2026-12-23-pet-play-design.md, "Talking"): what was heard goes to the orb assistant, and the
/// pet says and acts out the answer. In a chat it then listens again. No panel opens.
@MainActor
public final class PetTalk: ObservableObject {
  /// `opening`: the microphone gives no sound yet, and what is said now is lost (earbuds take most of a second).
  public enum State: Equatable, Sendable { case quiet, opening, listening, thinking, answering }

  /// The one small bubble beside it.
  public struct Caption: Equatable, Sendable {
    public var text: String
    /// The user's own words, as they're made out.
    public var isUser = false
    /// Markdown behind Show more.
    public var more: String?
  }

  /// What the pet has around it; tests stand in for all of it.
  @MainActor public struct Outside {
    public var listen: (PetTalk) -> Void
    /// The user stopped talking: the words are made out.
    public var release: () -> Void
    /// The microphone closes and what it heard is dropped.
    public var cancel: () -> Void
    public var loudness: () -> Float
    /// True when the user went quiet, so that the words are made out already if that was the end; false when they talk on.
    public var guess: (Bool) -> Void = { _ in }
    /// Those words, once they are there.
    public var guessed: () -> String? = { nil }
    /// False when it didn't end by itself: another trick, or the user picked it up.
    public var trick: (PetTrick) async -> Bool
    /// Stops a trick.
    public var halt: () -> Void
    var ask: (String) -> Bool = { OrbAssistant.shared.send($0) }
    var isWorking: () -> Bool = { OrbAssistant.shared.working }
    var say: (String) async -> Bool = { await PetVoice.say($0) }
    /// It will be said next.
    var ready: (String) -> Void = { PetVoice.ready($0) }
    var hush: () -> Void = { PetVoice.stop() }
    /// Why nothing may be said now.
    var silence: () -> String? = { SpeechQueue.quietReason() }
    /// Small talk it may answer by itself (`PetCore`), and that answer; nil sends the words to the assistant after all.
    var isChat: (String) -> Bool = { PetCore.shared.takes($0) }
    var chat: (String) async -> String? = { await PetCore.shared.reply(to: $0) }
    /// The voice and the assistant start while the user talks.
    var warm: () -> Void = {
      Task { try? await KokoroVoice.shared.prepare() }
      OrbAssistant.shared.prepare()
    }

    public init(listen: @escaping (PetTalk) -> Void, release: @escaping () -> Void, cancel: @escaping () -> Void,
                loudness: @escaping () -> Float, trick: @escaping (PetTrick) async -> Bool, halt: @escaping () -> Void) {
      (self.listen, self.release, self.cancel, self.loudness, self.trick, self.halt) = (listen, release, cancel, loudness, trick, halt)
    }
  }

  static let busy = "I'm still on your last question."

  @Published public private(set) var state = State.quiet
  /// It listens again after every answer.
  @Published public private(set) var isChatting = false
  @Published public private(set) var caption: Caption?
  /// The face that goes with what it is saying.
  @Published public private(set) var face: PetMood?
  /// The pointer is on the caption, or its detail is open: it stays.
  public var isReading = false

  private let outside: Outside
  /// Changes when what it was doing is over: nothing left of that goes on.
  private var turn = 0
  /// A question of the user's is with the assistant, and they still want the answer.
  private var isWaiting = false
  /// The microphone is open for it, or its words are being made out.
  private var isHearing = false
  private var misses = 0
  /// What is still to be said and done, and what the bubble shows once it is over.
  private var script: [PetScript.Step] = []
  private var closing: Caption?
  private var isPlaying = false
  /// The answer is said while Claude still writes it.
  private var isWriting = false
  /// The user cut in on it: the rest is shown and not said.
  private var isCutOff = false
  private var ear: Timer?
  private var fade: DispatchWorkItem?

  public init(_ outside: Outside) { self.outside = outside }

  public var isBusy: Bool { isChatting || state != .quiet }

  // MARK: A chat

  public func toggle() { isChatting ? end() : start() }

  public func start() {
    guard !isChatting else { return }
    end()
    guard outside.silence() == nil else { return show(Caption(text: "Not now: you're in a meeting, or Do not disturb is on.")) }
    isChatting = true
    misses = 0
    listen()
  }

  /// Everything stops, the microphone too, and an answer still to come is not said.
  public func end() {
    (isChatting, isWaiting) = (false, false)
    stop()
    caption = nil
    state = .quiet
    guard isHearing else { return }
    isHearing = false
    outside.cancel()
  }

  /// The pet was clicked: true when that only stopped it talking or listening.
  public func tapped() -> Bool {
    if state == .answering {
      stop()
      // The rest of an answer still being written isn't wanted either.
      if isCutOff { isWaiting = false }
      caption = nil
      settle()
      return true
    }
    guard isChatting else { return false }
    end()
    return true
  }

  /// The microphone is opening for an fn hold, wherever its words go: the pet stops talking, and the chat is over.
  public func makeWay() {
    guard !isHearing else { return }
    isChatting = false
    guard state == .answering else { return }
    stop()
    caption = nil
    settle()
  }

  private func listen() {
    guard outside.silence() == nil else {
      isChatting = false
      state = .quiet
      return
    }
    isHearing = true
    state = .opening
    outside.listen(self)
  }

  // MARK: Hearing (`AssistantVoice`)

  func began() {
    if state == .answering || isWriting { stop() }
    isHearing = true
    state = .opening
    outside.warm()
    var end = SpeechEnd(), wasPausing = false
    ear?.invalidate()
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let level = self.outside.loudness()
        if level > 0, self.state == .opening { self.state = .listening }
        // A hold ends when the key is let go.
        guard self.isChatting else { return }
        let event = end.add(level, at: ProcessInfo.processInfo.systemUptime)
        if event == nil, end.isPausing != wasPausing {
          wasPausing = end.isPausing
          self.outside.guess(wasPausing)
        }
        let guessed = wasPausing ? self.outside.guessed() : nil
        end.isWhole = guessed.map { PetCommand.isWhole($0, name: Prefs.petName) } ?? false
        if let guessed, !guessed.isEmpty, self.caption?.text != guessed { self.heard(guessed) }
        guard let event else { return }
        self.stopEar()
        if event == .ended { self.outside.release() } else { self.outside.cancel() }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    ear = timer
  }

  func heard(_ partial: String) { show(Caption(text: partial, isUser: true), fades: false) }

  func transcribing() {
    stopEar()
    state = .thinking
  }

  func finished(_ text: String) {
    stopEar()
    isHearing = false
    misses = 0
    show(Caption(text: text, isUser: true), fades: false)
    switch PetCommand.of(text, name: Prefs.petName) {
    case .bye:
      isChatting = false
      play([.say("Bye! I'll be right here.", .done), .trick(.wave)])
    case .trick(let trick) where [.flip, .spin, .dance].contains(trick):
      play([.say("Ooh, watch this!", .curious), .trick(trick), .say("Ta-da!", .done)])
    case .trick(let trick): play([.trick(trick)])
    case nil:
      state = .thinking
      guard outside.isChat(text) else { return ask(text) }
      let mine = turn
      Task {
        let line = await outside.chat(text)
        // It was stopped, or the user is already saying the next thing.
        guard mine == turn, !isHearing else { return }
        if let line { play([.say(line, .done)]) } else { ask(text) }
      }
    }
  }

  private func ask(_ text: String) {
    if !outside.ask(text) { play([.say(Self.busy, nil)]) }
  }

  func failed(_ message: String) {
    stopEar()
    isHearing = false
    // Once more, then the microphone closes: a noisy room must not keep it open.
    let again = isChatting && message == DictationController.nothingHeard && misses == 0
    misses += 1
    if !again { isChatting = false }
    if !message.isEmpty { show(Caption(text: message)) } else if caption?.isUser == true { caption = nil }
    settle()
  }

  // MARK: Answering (`OrbAssistant`)

  /// The question is with the assistant.
  func asked() {
    (isWaiting, isWriting, isCutOff) = (true, false, false)
    if !isHearing { state = .thinking }
  }

  /// A sentence of the answer, as soon as it is written.
  func saying(_ sentence: String) {
    guard isWaiting, !isCutOff else { return }
    // The user is already saying the next thing.
    guard !isHearing else { return isCutOff = true }
    // A face stays until the next one.
    var last = isWriting ? script.last?.face ?? face : nil
    let steps = PetScript.steps(sentence).map { step -> PetScript.Step in
      guard case .say(let words, let new) = step else { return step }
      last = new ?? last
      return .say(words, last)
    }
    guard !steps.isEmpty else { return }
    if !isWriting, !isPlaying { stop() }
    let said = isWriting ? closing?.text : nil
    isWriting = true
    let words = [said, PetScript.words(sentence)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    closing = words.isEmpty ? nil : Caption(text: words)
    if let closing { show(closing, fades: false) }
    follow(with: steps)
  }

  func answered(_ spoken: String, detail: String?) {
    guard isWaiting else { return }
    isWaiting = false
    let words = PetScript.words(spoken)
    let more = detail.flatMap { $0.isEmpty ? nil : $0 }
    let caption = words.isEmpty && more == nil ? nil : Caption(text: words.isEmpty ? "Here you go." : words, more: more)
    // The user is already saying the next thing, or cut in: shown, not said over them.
    if isHearing || isCutOff {
      isCutOff = false
      if let caption { show(caption) }
      if !isHearing, !isPlaying { settle() }
      return
    }
    guard isWriting else { return play(PetScript.steps(spoken), caption: caption) }
    // It has it all already, but for the detail.
    isWriting = false
    if let more {
      closing = Caption(text: closing?.text ?? "Here you go.", more: more)
      if let closing { show(closing, fades: false) }
    }
    if !isPlaying { finish() }
  }

  /// The answer takes longer than usual: it says so, and goes on thinking.
  func looking() {
    guard isWaiting, !isHearing, !isWriting, !isCutOff else { return }
    play([.say("Let me look into that.", .curious)])
  }

  /// A thought of its own, shown and not said.
  public func muse(_ text: String) {
    guard !isBusy, outside.silence() == nil else { return }
    show(Caption(text: text))
  }

  /// No answer is coming; Glance's card says why.
  func gaveUp() {
    guard isWaiting else { return }
    isWaiting = false
    isChatting = false
    if isWriting { stop() }
    if caption?.isUser == true { caption = nil }
    if !isHearing { settle() }
  }

  /// Says and does these one after another.
  public func play(_ steps: [PetScript.Step], caption: Caption? = nil, captioned: Bool = true) {
    stop()
    let words = steps.compactMap { if case .say(let words, _) = $0 { words } else { nil } }.joined(separator: " ")
    closing = caption ?? (words.isEmpty || !captioned ? nil : Caption(text: words))
    if let closing { show(closing, fades: false) } else { self.caption = nil }
    follow(with: steps)
  }

  /// After what it is saying and doing now, or at once. What waits is made meanwhile, so no gap is heard.
  private func follow(with steps: [PetScript.Step]) {
    for (index, step) in steps.enumerated() where isPlaying || index > 0 {
      if case .say(let words, _) = step, isAloud { outside.ready(words) }
    }
    script += steps
    guard !isPlaying else { return }
    isPlaying = true
    state = .answering
    let mine = turn
    Task {
      while mine == turn, !script.isEmpty {
        switch script.removeFirst() {
        case .say(let words, let face):
          self.face = face
          guard isAloud else { continue }
          let spoken = await outside.say(words)
          guard mine == turn else { return }
          if !spoken {
            script = []
            if isWriting { (isWriting, isCutOff) = (false, true) }
          }
        case .trick(let trick):
          face = nil
          _ = await outside.trick(trick)
        }
      }
      guard mine == turn else { return }
      isPlaying = false
      // The next sentence isn't written yet: Claude is looking something up.
      if isWriting { (face, state) = (nil, .thinking) } else { finish() }
    }
  }

  /// Mute is for the messages it brings by itself; an answer was asked for.
  private var isAloud: Bool { outside.silence() == nil }

  private func finish() {
    face = nil
    if let closing { fadeSoon(after: 1.6 + (isAloud ? 0 : Double(closing.text.count) * 0.075)) }
    settle()
  }

  // MARK: -

  private func stop() {
    turn += 1
    face = nil
    (script, isPlaying) = ([], false)
    if isWriting { (isWriting, isCutOff) = (false, true) }
    stopEar()
    fade?.cancel()
    outside.hush()
    outside.halt()
  }

  private func stopEar() {
    ear?.invalidate()
    ear = nil
  }

  /// What it does with nothing more to say.
  private func settle() {
    if isWaiting, outside.isWorking() { state = .thinking } else if isChatting { listen() } else { state = .quiet }
  }

  private func show(_ caption: Caption, fades: Bool = true) {
    fade?.cancel()
    isReading = false
    self.caption = caption
    if fades { fadeSoon(after: 1.6 + Double(caption.text.count) * 0.075) }
  }

  private func fadeSoon(after seconds: Double) {
    fade?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        if self.isReading { self.fadeSoon(after: 1) } else { self.caption = nil }
      }
    }
    fade = work
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }
}
