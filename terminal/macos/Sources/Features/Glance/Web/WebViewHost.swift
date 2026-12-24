import SwiftUI
import WebKit

/// A tab's web view in SwiftUI. The view is moved into this container from wherever it was, so a tab that rebuilds
/// its SwiftUI keeps the same page.
struct WebViewHost: NSViewRepresentable {
    let view: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        show(in: container, context.coordinator)
        return container
    }

    /// Another tab's page in the same place. Only when it's another one: a page floated in its own window stays there.
    func updateNSView(_ container: NSView, context: Context) {
        guard context.coordinator.shown !== view else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        show(in: container, context.coordinator)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator { weak var shown: WKWebView? }

    private func show(in container: NSView, _ coordinator: Coordinator) {
        coordinator.shown = view
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
    }
}
