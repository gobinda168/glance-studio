import AppKit
import GlanceCore

/// What every orb shares beyond the panel's status: what the notification card is about (a meeting due, input required), where
/// the visible orbs are, and a click on any of them, which is the card's.
@MainActor
public enum OrbAttention {
  public static let changed = Notification.Name("dev.glance.orbAttention")
  /// `meeting` or `waiting`, from the cards (`NoticeCards`); nil when none asks for the user.
  public private(set) static var cards: String?
  /// The oldest pending Claude prompt's caption ("my-app needs you: Bash command"); the orbs show `waiting`.
  public private(set) static var prompt: String?

  private final class Entry {
    weak var orb: AnyObject?
    let frame: () -> NSRect?

    init(orb: AnyObject, frame: @escaping () -> NSRect?) {
      self.orb = orb
      self.frame = frame
    }
  }

  private static var entries: [Entry] = []

  /// The orb channel's mode (`ChannelBook.orbMode`): listening, waiting, error, working, speaking, done; nil leaves
  /// the orb to the panel.
  public private(set) static var channelMode: String?
  /// What the latest session said it's doing ("glance: Running tests"), for the orb's tooltip.
  public private(set) static var caption: String?

  /// The mode an orb shows for the panel's `mode` (`OrbModes.pick`).
  public static func mode(_ panelMode: String) -> String {
    OrbModes.pick(panel: panelMode, channel: channelMode, cards: cards, prompt: prompt != nil)
  }

  public static func setPrompt(_ caption: String?) {
    guard caption != prompt else { return }
    prompt = caption
    NotificationCenter.default.post(name: changed, object: nil)
  }

  /// The orbs' tooltip: a pending prompt first, then the channel's caption.
  public static var tooltip: String? { prompt ?? caption }

  /// Some Glance orb (Studio's, the editor orb) is on screen; the floating orb stays away then.
  public static var anyOrbVisible: Bool { !visibleOrbFrames.isEmpty }

  static func setChannel(mode: String?, caption: String?) {
    guard mode != channelMode || caption != self.caption else { return }
    channelMode = mode
    self.caption = caption
    NotificationCenter.default.post(name: changed, object: nil)
  }

  static func setCards(_ mode: String?) {
    guard mode != cards else { return }
    cards = mode
    NotificationCenter.default.post(name: changed, object: nil)
  }

  /// An orb reports its body's frame in screen coordinates (nil while it can't be seen), for as long as it lives.
  public static func register(_ orb: AnyObject, frame: @escaping () -> NSRect?) {
    entries.removeAll { $0.orb == nil || $0.orb === orb }
    entries.append(Entry(orb: orb, frame: frame))
  }

  static var visibleOrbFrames: [NSRect] {
    entries.filter { $0.orb != nil }.compactMap { $0.frame() }
  }

  /// An orb was clicked: true when the notification card, or one put away, took the click.
  public static func orbClicked() -> Bool { NoticeCards.shared.tap() }
}
