import AppKit
import Carbon
import GlanceCore
import GlanceKit
import SwiftUI

/// The Needs you panel (spec 2026-12-23-tasks-board-design.md §3; the replica's `needsyou.js`): goes through the sessions
/// waiting for the user, one at a time, over any app. ⌃⌥A, or a click on an orb while a prompt waits, opens it. It takes the
/// keyboard without bringing Studio forward.
@MainActor
final class NeedsYouPanel {
    static let shared = NeedsYouPanel()
    static let width: CGFloat = 456
    /// Room round the card for its shadow.
    static let margin: CGFloat = 24
    private static let signature = OSType(0x474C_4E59) // 'GLNY'

    static var isOn: Bool { StudioFeatures.shared.petOn }
    /// Studio's app-wide key monitor lets the panel's keys, and the pet's boxes', through untouched.
    nonisolated static func owns(_ window: NSWindow?) -> Bool { window is GlanceKeyPanel }

    private let model = NeedsYouPanelModel()
    private var window: GlanceKeyPanel?
    private var hotKey: EventHotKeyRef?
    private var handlerInstalled = false
    private(set) var isOpen = false
    /// The card's corner on screen this showing, and whether it grows up from it (beside an orb low on the screen).
    private var corner = NSPoint.zero
    private var growsUp = false
    private var height: CGFloat = 200

    private init() { model.onEmpty = { [weak self] in self?.close() } }

    // MARK: Opening

    func toggle() { isOpen ? close() : open() }
    /// At one session (a line of Catch me up).
    func open(at session: String) {
        open()
        model.pick(session)
    }
    /// It stays beside the pet.
    func petMoved() { if isOpen { place() } }

    func open() {
        guard Self.isOn, !isOpen else { return }
        isOpen = true
        PetOrb.shared.caption.hide()
        NoticeCards.shared.refresh()
        BoardModel.shared.startQueue()
        model.start()
        let window = self.window ?? makeWindow()
        self.window = window
        anchor()
        place()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        model.stop()
        BoardModel.shared.stopQueue()
        window?.orderOut(nil)
        NoticeCards.shared.refresh()
    }

    /// Opens the session on screen. The panel stays, and says why, when it can't.
    private func openSession() {
        guard let item = model.item else { return }
        if item.isUnclaimed, let prompt = item.prompt {
            NeedsYouCards.onOpen?(prompt)
            return close()
        }
        BoardModel.shared.notice = nil
        // The Claude app comes forward by itself.
        if case .claudeApp = item.session.place {} else { NSApp.activate(ignoringOtherApps: true) }
        BoardActions.open(item.session, from: SettingsTabController.frontWindow)
        settleOpen()
    }

    private func resumeSession() {
        guard let item = model.item else { return }
        BoardModel.shared.notice = nil
        NSApp.activate(ignoringOtherApps: true)
        BoardActions.resume(item.session, from: SettingsTabController.frontWindow) { [weak self] _ in self?.settleOpen() }
    }

    private func settleOpen() {
        if let why = BoardModel.shared.notice { model.show(problem: why) } else { close() }
    }

    // MARK: Keys

    /// ⌃⌥A is held only while the feature is on.
    func sync() {
        if Self.isOn { registerHotKey() } else {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            close()
        }
    }

    private func registerHotKey() {
        guard hotKey == nil else { return }
        if !handlerInstalled {
            handlerInstalled = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard id.signature == NeedsYouPanel.signature else { return OSStatus(eventNotHandledErr) }
                MainActor.assumeIsolated { NeedsYouPanel.shared.hotKeyPressed() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_A), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &ref) == noErr {
            hotKey = ref
        } else {
            NSLog("Glance: ⌃⌥A (Needs you) is taken by another app")
        }
    }

    /// Open without the keyboard, it takes it; else it opens or closes.
    private func hotKeyPressed() {
        if isOpen, let window, !window.isKeyWindow { window.makeKeyAndOrderFront(nil) } else { toggle() }
    }

    /// The panel's keys, ahead of its field.
    private func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (flags, Int(event.keyCode)) {
        case ([], kVK_Escape), (.command, kVK_ANSI_W): close()
        case (.command, kVK_Return), (.command, kVK_ANSI_KeypadEnter): model.send()
        case (.option, kVK_DownArrow): model.go(1)
        case (.option, kVK_UpArrow): model.go(-1)
        case (.option, kVK_ANSI_L): model.putOff()
        case (.option, kVK_ANSI_E): model.explainSimply()
        case (.option, kVK_ANSI_O): openSession()
        default: return false
        }
        return true
    }

    // MARK: The window

    private func makeWindow() -> GlanceKeyPanel {
        let window = GlanceKeyPanel(title: "Sessions that need you")
        window.onKey = { [weak self] in self?.key($0) ?? false }
        let actions = NeedsYouPanelView.Actions(close: { [weak self] in self?.close() }, open: { [weak self] in self?.openSession() },
                                                resume: { [weak self] in self?.resumeSession() },
                                                measured: { [weak self] in self?.measured($0) })
        let host = FirstMouseHostingView(rootView: NeedsYouPanelView(model: model, actions: actions))
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    /// Beside the floating orb when it shows (`place` puts it beside the pet), else the top right of the screen the pointer is on.
    private func anchor() {
        if let orb = NeedsYouOrb.shared.visibleFrame,
           let area = NSScreen.screens.first(where: { $0.frame.intersects(orb) })?.visibleFrame {
            growsUp = orb.midY < area.midY
            let right = min(max(orb.maxX, area.minX + Self.width + 12), area.maxX - 12)
            corner = NSPoint(x: right, y: growsUp ? orb.maxY : orb.minY)
        } else {
            let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
            growsUp = false
            corner = NSPoint(x: area.maxX - 12, y: area.maxY - 12)
        }
    }

    private func place() {
        guard let window else { return }
        if let card = PetOrb.shared.beside(CGSize(width: Self.width, height: height)) {
            window.setFrame(card.insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
            return
        }
        let area = NSScreen.screens.first { $0.frame.contains(NSPoint(x: corner.x - 1, y: corner.y - 1)) }?.visibleFrame
        var bottom = growsUp ? corner.y : corner.y - height
        if let area { bottom = max(area.minY + 12, min(bottom, area.maxY - 12 - height)) }
        let card = NSRect(x: corner.x - Self.width, y: bottom, width: Self.width, height: height)
        window.setFrame(card.insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
    }

    private func measured(_ height: CGFloat) {
        guard height > 0, height != self.height else { return }
        self.height = height
        if isOpen { place() }
    }
}
