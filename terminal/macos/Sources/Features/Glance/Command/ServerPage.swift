import AppKit
import Combine
import GlanceCore

/// A dev server's page floating above Command, on its desktop site. No tab opens or changes; closing it ends the page.
@MainActor
final class ServerPage {
    private static var open: [Int: ServerPage] = [:]

    private let page = WebPage()
    private var window: FloatingCallWindow?
    private var failure: AnyCancellable?
    private var loaded: AnyCancellable?

    static func show(_ server: LocalServer) {
        // shortcut: http only, when a dev server with its own certificate comes up.
        guard let url = URL(string: "http://localhost:\(server.port)/") else { return }
        if let shown = open[server.port] {
            shown.page.load(url)
            shown.window?.bringForward()
        } else {
            open[server.port] = ServerPage(url: url, port: server.port)
        }
    }

    private init(url: URL, port: Int) {
        window = FloatingCallWindow(webView: page.webView, title: "localhost:\(port)", ownPage: true) { ServerPage.close(port) }
        // A database or an API listens too, and an empty window would say nothing.
        // Only the first load: later a server may be restarting.
        loaded = page.webView.publisher(for: \.isLoading).dropFirst().filter { !$0 }.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { if self?.page.webView.url != nil, self?.page.loadError == nil { self?.failure = nil } }
        }
        failure = page.$loadError.compactMap { $0 }.receive(on: DispatchQueue.main).sink { _ in
            MainActor.assumeIsolated {
                ServerPage.close(port)
                BoardModel.shared.notice = "localhost:\(port) has no page to show."
            }
        }
        page.load(url)
    }

    private static func close(_ port: Int) {
        guard let shown = open.removeValue(forKey: port) else { return }
        shown.window?.dismiss()
        shown.page.capture.detach()
        shown.page.close()
    }
}
