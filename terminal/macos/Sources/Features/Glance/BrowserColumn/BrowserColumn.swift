import AppKit
import GlanceCore

/// Shows and hides a terminal's browser (⌥⌘O, the globe, the palette, links, Claude). Terminal tabs only, only with
/// Feature.browserColumn.
@MainActor
enum BrowserColumn {
    static var isEnabled: Bool { StudioFeatures.shared.isOn(.browserColumn) }

    static func controller(_ window: NSWindow?) -> BaseTerminalController? {
        window?.windowController as? BaseTerminalController
    }

    static func isAvailable(_ window: NSWindow?) -> Bool { isEnabled && controller(window) != nil }

    /// The browser of the terminal you're in.
    static func toggle(_ window: NSWindow?) {
        if isAvailable(window), let model = controller(window)?.browserColumn { toggle(model) }
    }

    /// Beside the browser, with Feature.commandCenter.
    static var hasSideChat: Bool { isEnabled && StudioFeatures.shared.isOn(.commandCenter) }

    static func toggleSideChat(_ model: BrowserColumnModel) {
        if model.isOpen, model.half == .sideChat { return set(false, model) }
        model.half = .sideChat
        set(true, model)
        model.side.focus += 1
    }

    static func toggle(_ model: BrowserColumnModel) {
        // Open on the side chat: the globe turns it to the browser.
        let turns = model.isOpen && model.half == .sideChat
        model.half = .browser
        if !turns { set(!model.isOpen, model) }
        if model.isOpen, model.selected.url == nil { model.addressFocus += 1 }
    }

    /// Nothing moves on screen when the terminal isn't the one you're in: its browser is there when you go to it.
    static func set(_ open: Bool, _ model: BrowserColumnModel) {
        guard model.isOpen != open else { return }
        model.isOpen = open
        guard let controller = model.controller else { return }
        controller.syncBrowserColumn()
        controller.window?.invalidateRestorableState()
        // Closing gives the keyboard back to the terminal.
        if !open, controller.browserColumn === model, let surface = controller.focusedSurface {
            controller.window?.makeFirstResponder(surface)
        }
    }

    /// A web link the user opened from `terminal`, into its browser, which opens if it was closed.
    static func open(_ url: URL, from terminal: Ghostty.SurfaceView) {
        guard isEnabled else { return }
        terminal.browser.half = .browser
        terminal.browser.open(url)
        set(true, terminal.browser)
        // From a split beside the one you're in: go there, or the page would open out of sight.
        if terminal.browser.controller?.browserColumn !== terminal.browser { Ghostty.moveFocus(to: terminal) }
    }

    /// `terminal` left its tab. On the next turn it's either in another one, where its browser went with it, or closed.
    static func left(_ terminal: Ghostty.SurfaceView) {
        DispatchQueue.main.async {
            if BaseTerminalController.controller(owning: terminal) == nil { terminal.browser.shutdown() }
        }
    }

    /// Feature.browserColumn went off: every browser closes.
    static func featureSwitchedOff() {
        for controller in TerminalController.all { controller.surfaceTree.forEach { set(false, $0.browser) } }
    }
}
