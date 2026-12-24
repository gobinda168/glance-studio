import Combine
import Foundation
import GlanceCore

/// One tab of a browser column. Its web view is made only when the tab is shown (`wake`) and dropped by `sleep`,
/// which keeps the address for the next wake (spec 2026-11-24-browser-column-design.md §1 "Pages").
@MainActor
final class ColumnTab: ObservableObject, Identifiable {
    private static var made = 0
    /// A page's size until it shows: with none, nothing is laid out and Claude's clicks hit nothing.
    static let offscreenSize = NSSize(width: 1100, height: 800)
    let id = UUID()
    /// What Claude calls the tab; never used again in this run.
    let number: Int
    /// The next element number Claude's snapshots may use here (WebRef).
    var nextRef = 1
    @Published private(set) var page: WebPage?
    @Published private(set) var state = WebViewState()
    private var parked: URL?

    init(url: URL?) {
        parked = url
        Self.made += 1
        number = Self.made
    }

    /// Where the tab is, or where it goes when it wakes; nil for a New Tab.
    var url: URL? { page?.webView.url ?? parked }

    var title: String {
        if let title = page?.webView.title, !title.isEmpty { return title }
        return url.map(BrowserURL.displayHost) ?? "New Tab"
    }

    func wake() {
        guard page == nil, let parked else { return }
        load(parked)
    }

    func load(_ url: URL) {
        if page == nil {
            let made = WebPage()
            // Claude can work here while another terminal tab is in front; WebKit's default stops such a page.
            made.webView.configuration.preferences.inactiveSchedulingPolicy = .throttle
            made.webView.setFrameSize(Self.offscreenSize)
            made.capture.attach(tabKey: "column:\(number)")
            page = made
            state = WebViewState(made.webView)
        }
        page?.load(url)
    }

    func sleep() {
        guard let page else { return }
        parked = page.webView.url ?? parked
        OffscreenPages.release(page.webView)
        page.capture.detach()
        page.close()
        self.page = nil
        state = WebViewState()
    }
}
