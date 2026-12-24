import Foundation
import Testing
import WebKit
@testable import GlanceKit

/// The ordinary orb costs nothing while nothing happens (spec 2026-12-24-pet-3d-design.md, "Off").
@MainActor struct OrbRestTests {
  private final class Loaded: NSObject, WKNavigationDelegate {
    var done: CheckedContinuation<Void, Never>?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
  }

  /// orb.html with its timer held: `later()` is 45 seconds on.
  private func orb() async -> WKWebView {
    let configuration = WKWebViewConfiguration(), loaded = Loaded()
    configuration.websiteDataStore = .nonPersistent()
    configuration.userContentController.addUserScript(WKUserScript(source: """
      let held = null; window.setTimeout = (f, ms) => { held = f; window.heldFor = ms; return 1; }; window.clearTimeout = () => { held = null; };
      window.later = () => held && held();
      """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 80, height: 80), configuration: configuration)
    view.navigationDelegate = loaded
    await withCheckedContinuation { loaded.done = $0; view.loadFileURL(Resources.web.appendingPathComponent("orb.html"), allowingReadAccessTo: Resources.web) }
    return view
  }

  /// How many of its animations go on for ever.
  private func moving(_ view: WKWebView, after script: String = "") async throws -> Int {
    try await view.callAsyncJavaScript(script + "; return document.getAnimations().filter((a) => a.effect.getTiming().iterations === Infinity).length",
                                       contentWorld: .page) as? Int ?? -1
  }

  @Test func itIsStillWhileIdle() async throws {
    let view = await orb()
    #expect(try await moving(view) == 0)
    #expect(try await moving(view, after: "glanceOrb.state('waiting')") > 0)
    #expect(try await moving(view, after: "glanceOrb.state('idle')") == 0)
  }

  @Test(arguments: ["waiting", "meeting", "working", "reading", "done", "error"]) func itRestsAfter45Seconds(_ mode: String) async throws {
    let view = await orb()
    #expect(try await moving(view, after: "glanceOrb.state('\(mode)')") > 0)
    #expect(try await view.evaluateJavaScript("heldFor") as? Int == 45000)
    #expect(try await moving(view, after: "later()") == 0)
  }

  @Test(arguments: ["speaking", "listening"]) func itsVoiceKeepsMoving(_ mode: String) async throws {
    let view = await orb()
    #expect(try await moving(view, after: "glanceOrb.state('\(mode)'); later()") > 0)
  }
}
