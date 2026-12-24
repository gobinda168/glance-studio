import AppKit
import Carbon
import SwiftUI

/// A panel that floats over every app and takes the keyboard without bringing Studio forward: the notification card, Needs you, and the pet's boxes.
/// It offers each key to `onKey` first (as `QuickNoteWindow`), then does the edit keys itself: Studio may not be the active
/// app, so its menu can't be relied on for them.
public final class GlanceKeyPanel: NSPanel {
  public var onKey: ((NSEvent) -> Bool)?

  public init(title: String) {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 300), styleMask: [.borderless, .nonactivatingPanel],
         backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false // the content draws its own
    isReleasedWhenClosed = false
    animationBehavior = .none
    canHide = false // ⌘H on Studio leaves it: it belongs to every app
    self.title = title
  }

  public override var canBecomeKey: Bool { true }
  public override var canBecomeMain: Bool { false }

  /// ⌘-keys come here first, ahead of the main menu: ⌘W and ⌘↩ are Studio's too.
  public override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.type == .keyDown, takes(event) { return true }
    return super.performKeyEquivalent(with: event)
  }

  /// Esc with no field in the way: the panel's own already ran in `sendEvent`.
  public override func cancelOperation(_ sender: Any?) {}

  public override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, takes(event) { return }
    super.sendEvent(event)
  }

  private func takes(_ event: NSEvent) -> Bool {
    // Mid-composition (an input method's marked text) the keys belong to the field.
    if let text = firstResponder as? NSTextView, text.hasMarkedText() { return false }
    return onKey?(event) == true || edit(event)
  }

  private func edit(_ event: NSEvent) -> Bool {
    let action: Selector
    switch (event.modifierFlags.intersection([.command, .option, .control, .shift]), event.charactersIgnoringModifiers?.lowercased()) {
    case (.command, "c"): action = #selector(NSText.copy(_:))
    case (.command, "v"): action = #selector(NSText.paste(_:))
    case (.command, "x"): action = #selector(NSText.cut(_:))
    case (.command, "a"): action = #selector(NSText.selectAll(_:))
    case (.command, "z"): action = Selector(("undo:"))
    case ([.command, .shift], "z"): action = Selector(("redo:"))
    default: return false
    }
    return NSApp.sendAction(action, to: nil, from: self)
  }
}

/// The first click presses what's under it, even while another app is active.
public final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
