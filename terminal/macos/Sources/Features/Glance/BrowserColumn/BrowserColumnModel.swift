import AppKit
import Combine
import GlanceCore
import WebKit

/// A terminal's own browser: its tabs, the selected one, the width the user dragged to, open or closed. Owned by the
/// terminal (`SurfaceView`), so it goes where the terminal goes: another pane tab, another window, back from an undone
/// close. The window's column shows the browser of the terminal you're in (`BaseTerminalController.browserColumn`).
@MainActor
final class BrowserColumnModel: ObservableObject, AddressTarget {
    static let sleepAfter: TimeInterval = 600

    /// The column shows whenever this terminal is the one you're in. `BrowserColumn.set` changes it.
    @Published var isOpen = false {
        didSet { if isOpen != oldValue { isOpen ? stopSleepTimer() : startSleepTimer() } }
    }
    enum Half: Hashable { case browser, sideChat }
    @Published var half = Half.browser { didSet { if half != oldValue { controller?.syncBrowserColumn() } } }
    let side = SideChatModel()
    @Published private(set) var tabs: [ColumnTab] { didSet { tabs.forEach { $0.column = self } } }
    @Published private(set) var selectedID: UUID
    /// nil: 42% of the space (BrowserColumnLayout).
    @Published var savedWidth: Double?
    @Published var addressFocus = 0
    /// The Import sign-ins sheet is up.
    @Published var importing = false
    /// Claude in the column: at work (and at what), or stopped by the user until they let it go on.
    enum Claude: Equatable { case idle, working(String), stopped }
    @Published private(set) var claude = Claude.idle
    private var claudeCalls = 0
    private var claudeRest: Task<Void, Never>?
    private weak var terminal: Ghostty.SurfaceView?
    private var sleepTimer: Timer?

    init(terminal: Ghostty.SurfaceView) {
        self.terminal = terminal
        let first = ColumnTab(url: nil)
        tabs = [first]
        selectedID = first.id
        first.column = self
    }

    var selected: ColumnTab { tabs.first { $0.id == selectedID } ?? tabs[0] }

    /// What is in front, by the address it was opened with: its row and its links in the reply are lit.
    var front: URL? { isOpen && half == .browser ? selected.asked : nil }

    // MARK: AddressTarget

    /// Looked up each time: a terminal can move to another window.
    var controller: BaseTerminalController? { terminal.flatMap(BaseTerminalController.controller(owning:)) }
    var window: NSWindow? { controller?.window }
    var surface: Ghostty.SurfaceView? { terminal }
    var webView: WKWebView? { selected.page?.webView }
    var addressTabKey: String? { nil }

    func go(_ text: String) {
        guard let url = BrowserURL.resolve(text, engine: BrowserData.searchEngine) else { return }
        go(url)
    }

    func go(_ url: URL) {
        if BrowserURL.destination(url) == .system {
            NSWorkspace.shared.open(url)
            return
        }
        selected.load(url)
    }

    // MARK: Tabs

    func newTab(_ url: URL? = nil) {
        let tab = ColumnTab(url: nil)
        var list = BrowserColumnTabs(ids: tabs.map(\.id), selected: selectedID)!
        list.add(tab.id)
        tabs.insert(tab, at: list.ids.firstIndex(of: tab.id)!)
        selectedID = list.selected
        if let url { show(url) } else { addressFocus += 1 }
    }

    func select(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        selectedID = id
        selected.wake()
        // Out of the address field, or what was typed for the last tab would load in this one.
        if (window?.firstResponder as? NSTextView)?.isFieldEditor == true { window?.makeFirstResponder(nil) }
        if #available(macOS 15.4, *), let page = selected.page, page.folder == nil { BrowserExtensions.shared.activated(page) }
    }

    func close(_ id: UUID) {
        var list = BrowserColumnTabs(ids: tabs.map(\.id), selected: selectedID)!
        guard list.close(id) else { return }
        tabs.first { $0.id == id }?.sleep()
        tabs.removeAll { $0.id == id }
        selectedID = list.selected
        selected.wake()
    }

    /// A web link or a file from the terminal or the Hyperviz view: the tab that shows it, else the selected one when it's a
    /// New Tab, else a new one.
    func open(_ url: URL) {
        if let tab = tabs.first(where: { $0.asked == url || $0.url == url }) { return select(tab.id) }
        if selected.url != nil { return newTab(url) }
        // The tabs don't change, but what is in front does.
        objectWillChange.send()
        show(url)
    }

    private func show(_ url: URL) {
        if url.isFileURL, PanelFile(path: url.path) != nil { selected.load(url) } else { go(url) }
    }

    // MARK: Claude

    func claudeStarted(doing what: String) {
        claudeCalls += 1
        claudeRest?.cancel()
        claude = .working(what)
        // In a closed column its pages stay awake while it works, and sleep 10 minutes after.
        if !isOpen { startSleepTimer() }
    }

    /// The bar stays 5 seconds more, so it doesn't blink between calls.
    func claudeFinished() {
        claudeCalls -= 1
        guard claudeCalls == 0 else { return }
        claudeRest = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            tabs.compactMap { $0.page?.webView }.forEach(OffscreenPages.release)
            if case .working = claude { claude = .idle }
        }
    }

    func stopClaude() { claude = .stopped }
    func letClaudeContinue() { claude = .idle }

    // MARK: Showing

    /// The column came on screen, because it opened or its terminal is the one you're in again. The keyboard stays where
    /// it is: only opening it (`BrowserColumn.toggle`) puts it in the address field.
    func shown() {
        selected.wake()
        if #available(macOS 15.4, *), let page = selected.page, page.folder == nil { BrowserExtensions.shared.activated(page) }
    }

    /// The column left the screen. A focus request left standing would take the keyboard the next time it shows.
    func hidden() {
        guard !isOpen || half == .sideChat || controller?.browserColumn !== self else { return } // only moved within its window
        addressFocus = 0
    }

    /// A closed column's pages are dropped after 10 minutes unless it opens again.
    private func startSleepTimer() {
        stopSleepTimer()
        sleepTimer = Timer.scheduledTimer(withTimeInterval: Self.sleepAfter, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tabs.forEach { $0.sleep() } }
        }
    }

    private func stopSleepTimer() {
        sleepTimer?.invalidate()
        sleepTimer = nil
    }

    /// The terminal closed: no timer left behind, no page left alive. An undone close finds the addresses, and loads them.
    func shutdown() {
        stopSleepTimer()
        tabs.forEach { $0.sleep() }
        side.stop()
    }

    // MARK: Saving

    func saved() -> BrowserColumnSaved? {
        BrowserColumnSaved.make(open: isOpen, width: savedWidth, urls: tabs.map(\.url),
                                selected: tabs.firstIndex { $0.id == selectedID } ?? 0)
    }

    /// Back from a saved state: tabs parked on their addresses, nothing loads until the column shows.
    func restore(_ saved: BrowserColumnSaved) {
        tabs.forEach { $0.sleep() }
        let restored = saved.restoredURLs.map(ColumnTab.init(url:))
        tabs = restored
        selectedID = restored[saved.restoredSelection].id
        savedWidth = saved.width
        isOpen = saved.open
    }
}
