import AppKit
import WebKit

/// Keeps a page running while Claude works on it in a terminal you aren't looking at. WebKit calls a web view hidden when
/// it's in no window, or in one behind another tab or another app: its animation frames stop, so a menu or dialog that
/// fades in never appears. A page that isn't on screen moves to a window far off it until Claude is done or its
/// terminal shows.
@MainActor
enum OffscreenPages {
    private static let window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: ColumnTab.offscreenSize),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.setAccessibilityElement(false)
        return window
    }()

    /// Where a page was in a window that is now behind another tab or app: it goes back there.
    private static let homes = NSMapTable<WKWebView, NSView>.weakToWeakObjects()
    private static var watcher: NSObjectProtocol?

    /// `isVisible` is true of a window behind another tab too.
    private static func isOnScreen(_ window: NSWindow?) -> Bool { window?.occlusionState.contains(.visible) == true }

    static func host(_ view: WKWebView) {
        noticeCovered(false, by: view)
        guard view.window !== window, !isOnScreen(view.window), let content = window.contentView else { return }
        // Shown for a moment before its column was laid out: too small to read or click.
        if view.frame.width < 100 || view.frame.height < 100 { view.setFrameSize(ColumnTab.offscreenSize) }
        homes.setObject(view.window == nil ? nil : view.superview, forKey: view)
        watch()
        content.addSubview(view)
        window.orderBack(nil)
    }

    /// Claude is done with it, it's closing, or its terminal shows again.
    static func release(_ view: WKWebView) {
        noticeCovered(true, by: view)
        goHome(view)
    }

    private static func goHome(_ view: WKWebView) {
        if view.window === window {
            // Not over another page its place has taken since.
            if let home = homes.object(forKey: view), home.window != nil, home.subviews.isEmpty {
                view.frame = home.bounds
                home.addSubview(view)
            } else {
                view.removeFromSuperview()
            }
        }
        homes.removeObject(forKey: view)
        if window.contentView?.subviews.isEmpty == true { window.orderOut(nil) }
    }

    /// The user turned to a terminal whose page is here: the page goes back at once, Claude still at work or not.
    private static func watch() {
        guard watcher == nil else { return }
        watcher = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let shown = note.object as? NSWindow, shown !== window, isOnScreen(shown) else { return }
                for case let view as WKWebView in window.contentView?.subviews ?? []
                where homes.object(forKey: view)?.window === shown { goHome(view) }
            }
        }
    }

    /// This private WebKit switch keeps a page in a covered or off-screen window running. Without it the page still
    /// loads, reads and clicks; only its animations wait.
    private static func noticeCovered(_ on: Bool, by view: WKWebView) {
        let selector = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        guard view.responds(to: selector), let method = view.method(for: selector) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, ObjCBool) -> Void
        unsafeBitCast(method, to: Setter.self)(view, selector, ObjCBool(on))
    }
}
