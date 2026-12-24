import AppKit
import GlanceKit
import SwiftUI

/// Settings' secret editor in a window of its own, for the pet: there may be no Studio window to drop a sheet from. Studio
/// comes forward with it, so a revealed value keeps every protection it has in Settings (`SecretRevealPanel` closes when
/// Studio is no longer the active app).
@MainActor
enum SecretEditorWindow {
    private static var window: EditorWindow?

    static func show(_ target: SecretEditTarget, model: SecretsModel, done: @escaping () -> Void) {
        window?.close()
        let window = EditorWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        self.window = window
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Secret"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.isExcludedFromWindowsMenu = true
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        let host = NSHostingView(rootView: SecretEditorSheet(target: target, model: model,
                                                             formHeight: SecretEditorSheet.formHeight(in: area.height)) { [weak window] in window?.close() })
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
        window.onClose = { [weak window] in
            if self.window === window { self.window = nil }
            done()
        }
        // On screen before Studio comes forward, so macOS stays on this Space.
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private final class EditorWindow: NSWindow {
        var onClose: (() -> Void)?

        /// ⌘W is this window's, not a terminal tab's.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "w" {
                close()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        /// The editor holds what was typed: it goes at once, whichever way the window closed.
        override func close() {
            let onClose = self.onClose
            self.onClose = nil
            SecretRevealPanel.close()
            makeFirstResponder(nil)
            orderOut(nil)
            contentView = nil
            super.close()
            onClose?()
        }
    }
}
