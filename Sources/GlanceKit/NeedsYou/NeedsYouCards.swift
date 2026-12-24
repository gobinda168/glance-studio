import Foundation
import GlanceCore

/// Claude Code's own dialogs as cards (spec 2026-10-11-needs-input-orb-design.md §3): Studio reads them off its splits' screens and
/// types the answers. One card per split.
@MainActor
public enum NeedsYouCards {
  public static var onAnswer: ((PendingPrompt, PromptAnswer) -> Void)?
  public static var onOpen: ((PendingPrompt) -> Void)?

  private static var prompts: [String: PendingPrompt] = [:]
  /// Their dialog was answered in the terminal: the card says so for a moment.
  private static var settled: Set<String> = []

  static func id(_ surface: String) -> String { "prompt:" + surface }

  /// Every pending prompt. A new one waits behind the pet until it's revealed; the next question of the same call stays where
  /// the last one was.
  public static func update(_ pending: [PendingPrompt]) {
    let ids = Set(pending.map { id($0.surface) })
    for id in prompts.keys where !ids.contains(id) {
      prompts[id] = nil
      if !settled.contains(id) { NoticeCards.shared.drop(id) }
    }
    for prompt in pending {
      let id = id(prompt.surface), old = prompts[id], isNew = old?.call.id != prompt.call.id
      let asksAgain = isNew || old?.screen.question != prompt.screen.question
      if asksAgain { settled.remove(id) }
      show(prompt, fresh: asksAgain, away: isNew || NoticeCards.shared.isAway(id))
    }
  }

  /// Brings its card up, optionally with the keyboard in its field.
  public static func reveal(_ prompt: PendingPrompt, takeKeyboard: Bool) {
    show(prompt, fresh: true, away: false)
    NoticeCards.chime()
    if takeKeyboard, NoticeCards.shared.id == id(prompt.surface) { NoticeCards.shared.takeKeyboard() }
  }

  private static func show(_ prompt: PendingPrompt, fresh: Bool, away: Bool) {
    let id = id(prompt.surface)
    prompts[id] = prompt
    guard !settled.contains(id) else { return }
    NoticeCards.shared.show(id, .of(prompt, session: NoticeCards.shared.sessionName(prompt.surface)), fresh: fresh, away: away) { act, _ in
      // As it is now: a tick changes the same card.
      guard let prompt = prompts[id] else { return }
      switch act {
      case .answer(let index):
        let shown = prompt.shownAnswers
        if shown.indices.contains(index) { onAnswer?(prompt, shown[index].answer) }
      case .text(let words): onAnswer?(prompt, .note(words))
      case .submit: onAnswer?(prompt, .submit)
      case .open:
        NoticeCards.shared.putAway(id)
        onOpen?(prompt)
      case .close: NoticeCards.shared.putAway(id)
      default: break
      }
    }
  }

  /// The card's dialog was gone when its answer was about to be typed.
  public static func answeredElsewhere(_ surface: String) {
    let id = id(surface)
    guard let prompt = prompts[id], NoticeCards.shared.isShown(id) else { return }
    var face = CardFace.of(prompt, session: NoticeCards.shared.sessionName(surface))
    face.answeredElsewhere()
    settled.insert(id)
    NoticeCards.shared.show(id, face, fresh: false) { act, _ in if act == .close { NoticeCards.shared.drop(id) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
      MainActor.assumeIsolated { if settled.remove(id) != nil { NoticeCards.shared.drop(id) } }
    }
  }

  /// ⌥1–4 for the Needs you panel, from any app, until `releaseKeys`. The card on screen then answers by click only.
  public static func holdKeys(choices: Int, _ handler: @escaping (Int) -> Void) {
    CardHotKeys.shared.set(.panel, (0..<min(choices, 4)).map { .choice($0) }) { key in
      if case .choice(let index) = key { handler(index) }
    }
  }

  public static func releaseKeys() { CardHotKeys.shared.set(.panel, nil) { _ in } }
}
