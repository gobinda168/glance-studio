import AppKit
import ApplicationServices
import GhosttyKit
import GlanceCore

/// Hears two left and two right clicks on an empty spot, anywhere on screen (spec 2026-12-24-pet-gear-design.md). It only
/// listens: no click is held back, changed or kept. What is under one comes from Accessibility; when that isn't sure, or
/// isn't allowed, nothing happens, and it never asks for the permission.
@MainActor
final class PetCallMonitor {
    /// The spot, in AppKit's coordinates.
    var onCall: ((NSPoint) -> Void)?
    /// The pet has just been called: more clicks aren't for it.
    var isDeaf: () -> Bool = { false }

    private static var current: PetCallMonitor?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var retry: NSObjectProtocol?

    func start() {
        Self.current = self
        guard port == nil else { return }
        if retry == nil {
            // The permission may come later.
            retry = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PetCallMonitor.current?.start() }
            }
        }
        guard AXIsProcessTrusted() else { return }
        // On the system-wide element it counts for every question.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Float(PetSpot.patience))
        let mask = CGEventMask(1) << CGEventType.leftMouseDown.rawValue | CGEventMask(1) << CGEventType.rightMouseDown.rawValue
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
            MainActor.assumeIsolated { PetCallMonitor.current?.heard(type, event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return }
        self.port = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        // Menus run the loop in a mode of their own.
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func stop() {
        if let retry { NotificationCenter.default.removeObserver(retry) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        (retry, source, port) = (nil, nil, nil)
        if Self.current === self { Self.current = nil }
    }

    private func heard(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port, AXIsProcessTrusted() { CGEvent.tapEnable(tap: port, enable: true) }
            return
        }
        guard !isDeaf() else { return }
        // From the main display's upper left there, from its lower left here.
        let spot = event.location, here = NSPoint(x: spot.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - spot.y)
        let press = PetCall.Press(right: type == .rightMouseDown, at: spot, time: CACurrentMediaTime()), app = Self.app(at: here)
        // Glance's own windows answer on the thread that asks, and WebKit ends the app on any but the main one.
        let ours = app == getpid() ? Self.ownWindows(at: here) ?? PetSpot.under(spot, in: app) : nil
        PetSpot.queue.async {
            guard PetSpot.call.add(press, on: ours ?? PetSpot.under(spot, in: app)) else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { PetCallMonitor.current?.onCall?(here) } }
            // The last right click may only now be opening its menu.
            (ours == nil ? PetSpot.queue : .main).asyncAfter(deadline: .now() + 0.15) { PetSpot.closeMenu(at: spot, in: app) }
        }
    }

    /// Whose window a click there goes to; 0, which answers nothing, when that can't be told.
    private static func app(at point: NSPoint) -> pid_t {
        let window = CGWindowID(max(0, NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)))
        let found = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[CFString: Any]]
        return found?.first?[kCGWindowOwnerPID] as? pid_t ?? 0
    }

    /// What Glance knows of its own windows: a terminal is empty unless its program takes the mouse or a link is there.
    private static func ownWindows(at point: NSPoint) -> PetCall.Under? {
        guard let window = NSApp.window(withWindowNumber: NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)) else { return nil }
        if PetOrb.shared.owns(window) { return .taken }
        guard let frame = window.contentView?.superview else { return nil }
        var view = frame.hitTest(window.convertPoint(fromScreen: point))
        while let now = view, !(now is Ghostty.SurfaceView) { view = now.superview }
        guard let terminal = view as? Ghostty.SurfaceView else { return nil }
        return terminal.surfaceModel?.mouseCaptured == true || terminal.hoverUrl != nil ? .taken : .empty
    }
}

/// Accessibility's answers. Other apps are asked on `queue`, so that a slow one never holds Glance up; Glance itself on the
/// main thread. Each question names its app, so one for another app can't end up in Glance's windows.
private enum PetSpot {
    static let queue = DispatchQueue(label: "glance.pet.call", qos: .userInitiated)
    static var call = PetCall()

    static let patience = 0.1
    /// Things that take a click, a key or a drag.
    private static let taking: Set<String> = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXMenuBar", "AXMenuExtra",
        "AXTabGroup", "AXSlider", "AXIncrementor", "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXDisclosureTriangle", "AXRow", "AXCell",
        "AXDockItem", "AXScrollBar", "AXValueIndicator", "AXSplitter", "AXColorWell", "AXSwitch", "AXIcon", "AXHandle", "AXGrowArea",
    ]
    /// Past these it's the window's own business.
    private static let whole: Set<String> = ["AXWindow", "AXSheet", "AXWebArea", "AXApplication"]
    /// Apps built on these say what is in them only sometimes.
    private static let quiet = ["Electron Framework", "Google Chrome Framework", "Chromium Framework", "Microsoft Edge Framework", "Brave Browser Framework"]

    static func under(_ point: CGPoint, in app: pid_t) -> PetCall.Under {
        let start = CACurrentMediaTime()
        guard let hit = element(at: point, in: app) else { return .unsure }
        var roles: [String] = [], presses = false
        for element in chain(hit) {
            let role = role(element)
            guard CACurrentMediaTime() - start <= patience else { return .unsure }
            roles.append(role)
            if whole.contains(role) { break }
            presses = presses || canPress(element)
        }
        if presses || !taking.isDisjoint(with: roles) { return .taken }
        if roles.contains("AXMenu") { return .menu }
        return !roles.contains("AXWebArea") && isQuiet(hit) ? .unsure : .empty
    }

    /// Asks a right-click menu that is still open there to go away, and nothing else.
    static func closeMenu(at point: CGPoint, in app: pid_t) {
        for (x, y) in [(0.0, 0.0), (8, 8), (8, -8), (-8, 8), (-8, -8)] {
            guard let hit = element(at: CGPoint(x: point.x + x, y: point.y + y), in: app), let menu = chain(hit).first(where: { role($0) == "AXMenu" }) else { continue }
            AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            return
        }
    }

    private static func element(at point: CGPoint, in app: pid_t) -> AXUIElement? {
        var element: AXUIElement?
        return AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(app), Float(point.x), Float(point.y), &element) == .success ? element : nil
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func role(_ element: AXUIElement) -> String { value(element, kAXRoleAttribute) as? String ?? "" }

    private static func canPress(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        AXUIElementCopyActionNames(element, &names)
        return (names as? [String])?.contains(kAXPressAction) == true
    }

    /// It and what it is in, from the inside out, each asked for only when it is needed.
    private static func chain(_ element: AXUIElement) -> some Sequence<AXUIElement> {
        sequence(first: element) { child in
            guard let parent = value(child, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            return (parent as! AXUIElement)
        }.prefix(14)
    }

    private static func isQuiet(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, let app = NSRunningApplication(processIdentifier: pid)?.bundleURL else { return true }
        return quiet.contains { FileManager.default.fileExists(atPath: app.appendingPathComponent("Contents/Frameworks/\($0).framework").path) }
    }
}
