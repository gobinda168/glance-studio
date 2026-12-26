import AppKit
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
    /// The file from this Mac it shows; a page from disk has a `page` too.
    @Published private(set) var file: ColumnFile?
    /// The address it was opened with, whatever the page did since.
    private(set) var asked: URL?
    weak var column: BrowserColumnModel?
    private var parked: URL?

    init(url: URL?) {
        parked = url
        asked = url
        Self.made += 1
        number = Self.made
    }

    /// Where the tab is, or where it goes when it wakes; nil for a New Tab.
    var url: URL? { page?.webView.url ?? file?.url ?? parked }

    var title: String {
        if let url, url.isFileURL { return url.lastPathComponent }
        if let title = page?.webView.title, !title.isEmpty { return title }
        return url.map(BrowserURL.displayHost) ?? "New Tab"
    }

    func wake() {
        guard page == nil, file == nil, let parked else { return }
        load(parked)
    }

    func load(_ url: URL) {
        asked = url
        let kind = url.isFileURL ? PanelFile(path: url.path) : nil
        let folder = kind == nil ? nil : url.deletingLastPathComponent()
        // A page from this Mac has no sign-ins, so it never shares a web view with the web.
        if (kind != nil && kind != .web) || page?.folder != folder { drop() }
        file = kind.map { ColumnFile(url, kind: $0) }
        if let kind, kind != .web { return }
        if page == nil {
            let made = WebPage(folder: folder) { [weak self] url in
                // A file the panel can't show is only pointed at: a page from anywhere must not start a program.
                if url.isFileURL, PanelFile(path: url.path) == nil { return NSWorkspace.shared.activateFileViewerSelecting([url]) }
                self?.column?.open(url)
            }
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
        guard page != nil || file != nil else { return }
        parked = url
        file = nil
        drop()
    }

    private func drop() {
        guard let page else { return }
        OffscreenPages.release(page.webView)
        page.capture.detach()
        page.close()
        self.page = nil
        state = WebViewState()
    }
}
