import Carbon
import GlanceCore

/// Who has the ⌥ keys: the Needs you panel while it is open, else the card, which gets them back when the panel closes.
struct CardKeyClaims {
  enum Owner { case card, panel }

  var card: [CardFace.Key]?
  var panel: [CardFace.Key]?
  var owner: Owner { panel == nil ? .card : .panel }
  var wanted: [CardFace.Key] { panel ?? card ?? [] }
}

/// The keys shown on the card (⌥1–4, ⌥Y, ⌥N, ⌥O, ⌥R), system-wide, only while it shows. Carbon hot keys swallow the key, so the
/// app in front doesn't also type "¡" or "¥".
@MainActor
final class CardHotKeys {
  static let shared = CardHotKeys()
  private static let signature = OSType(0x474C_4348) // 'GLCH'
  private var refs: [EventHotKeyRef] = []
  private var keys: [UInt32: CardFace.Key] = [:]
  private var handlers: [CardKeyClaims.Owner: (CardFace.Key) -> Void] = [:]
  private var installed = false
  private var claims = CardKeyClaims()
  private var current: [CardFace.Key] = []

  /// The keys `owner` wants now; nil gives them up. The panel's claim, even with none, keeps the card from having any.
  func set(_ owner: CardKeyClaims.Owner, _ wanted: [CardFace.Key]?, handler: @escaping (CardFace.Key) -> Void) {
    handlers[owner] = handler
    switch owner {
    case .card: claims.card = wanted
    case .panel: claims.panel = wanted
    }
    guard claims.wanted != current else { return }
    unregister()
    current = claims.wanted
    guard !current.isEmpty else { return }
    installHandlerOnce()
    current.forEach { register(Self.code($0), $0) }
  }

  private static func code(_ key: CardFace.Key) -> Int {
    switch key {
    case .choice(let index): [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4][min(index, 3)]
    case .allow: kVK_ANSI_Y
    case .deny: kVK_ANSI_N
    case .open: kVK_ANSI_O
    case .reply: kVK_ANSI_R
    }
  }

  private func pressed(_ key: CardFace.Key) { handlers[claims.owner]?(key) }

  private func register(_ keyCode: Int, _ key: CardFace.Key) {
    let id = UInt32(keys.count + 1)
    var ref: EventHotKeyRef?
    let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
    if RegisterEventHotKey(UInt32(keyCode), UInt32(optionKey), hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr,
       let ref {
      refs.append(ref)
      keys[id] = key
    } else {
      NSLog("Glance: card shortcut \(keyCode) with ⌥ is taken by another app")
    }
  }

  private func unregister() {
    refs.forEach { UnregisterEventHotKey($0) }
    refs.removeAll()
    keys.removeAll()
  }

  private func installHandlerOnce() {
    guard !installed else { return }
    installed = true
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
      var hotKeyID = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
      guard hotKeyID.signature == CardHotKeys.signature else { return OSStatus(eventNotHandledErr) }
      let id = hotKeyID.id
      MainActor.assumeIsolated {
        if let key = CardHotKeys.shared.keys[id] { CardHotKeys.shared.pressed(key) }
      }
      return noErr
    }, 1, &spec, nil, nil)
  }
}
