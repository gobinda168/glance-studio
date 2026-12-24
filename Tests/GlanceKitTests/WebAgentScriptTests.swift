import Foundation
import GlanceCore
import Testing
import WebKit

// WebAgentScript in a real WKWebView that is in no window, as a background tab's is.

@MainActor
private final class Page: NSObject, WKNavigationDelegate {
  /// Held: WebKit drops a named world nothing refers to, and the script's state with it.
  static let world = WKContentWorld.world(name: WebAgentScript.world)
  let view: WKWebView
  private var loaded: CheckedContinuation<Void, Never>?

  init(_ html: String) async {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.preferences.inactiveSchedulingPolicy = .none
    view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
    super.init()
    view.navigationDelegate = self
    await load(html)
  }

  func load(_ html: String) async {
    await withCheckedContinuation { continuation in
      loaded = continuation
      view.loadHTMLString(html, baseURL: URL(string: "https://example.com/"))
    }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loaded?.resume()
    loaded = nil
  }

  func call(_ op: String, _ args: [String: Any] = [:]) async throws -> JSONValue {
    let text = try await view.callAsyncJavaScript(WebAgentScript.body, arguments: ["op": op, "args": args], in: nil,
                                                  contentWorld: Self.world) as? String
    return try #require(text.flatMap(JSONValue.parse))
  }

  func snapshot(from: Int = 1) async throws -> (text: String, next: Int) {
    let value = try await call("snapshot", ["tab": 3, "from": from])
    return (value["text"]?.string ?? "", value["next"]?.int ?? 0)
  }

  /// The number of the line holding `text`.
  func ref(_ text: String) async throws -> Int {
    let line = try #require(try await snapshot().text.components(separatedBy: "\n").first { $0.contains(text) })
    return try #require(WebRef(String(line.prefix { $0 != "]" }.dropFirst()))?.number)
  }

  func js(_ body: String) async throws -> String? {
    try await view.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page) as? String
  }
}

@MainActor @Suite(.serialized) struct WebAgentScriptTests {
  @Test func aSnapshotReadsLikeThePage() async throws {
    let page = await Page("""
      <h1>Pull request</h1><p>Two <b>files</b> changed.</p><ul><li>One</li></ul><p style="display:none">secret</p>
      <button>Merge</button> <a href="/docs">Docs</a> <a href="https://other.com/x">Other</a>
      <label>Search <input value="abc"></label><input type="password" aria-label="Password" value="hunter2">
      <input type="checkbox" aria-label="Agree" checked><select aria-label="Size"><option>S<option selected>L</select>
      <button disabled>Later</button><div id="host"></div>
      <script>host.attachShadow({mode:"open"}).innerHTML = "<button>In shadow</button>"</script>
      """)
    let text = try await page.snapshot().text
    for expected in ["# Pull request", "Two files changed.", "- One", #"[3.1] button "Merge""#, #"link "Docs" → /docs"#,
                     #"link "Other" → https://other.com/x"#, #"input "Search" = "abc""#, #"input "Password" = •••"#,
                     #"checkbox "Agree" checked"#, #"select "Size" = "L" options: S | L"#, #"button "Later" (disabled)"#,
                     #"button "In shadow""#] {
      #expect(text.contains(expected), "\(expected) in\n\(text)")
    }
    #expect(!text.contains("secret") && !text.contains("hunter2"))
  }

  @Test func aRefFromTheLastPageIsGoneNotAnotherElement() async throws {
    let page = await Page("<button>Cancel</button>")
    let (_, next) = try await page.snapshot()
    await page.load("<button>Delete</button>")
    #expect(try await page.snapshot(from: next).text.contains("[3.2] button"))
    #expect(try await page.call("click", ["ref": 1])["gone"] == true)
  }

  @Test func typingReachesAReactStyleField() async throws {
    // React wraps the element's own `value` and ignores an input event whose value it already saw.
    let page = await Page("""
      <input id="f" aria-label="Name"><script>
      const d = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value"); let seen = "";
      Object.defineProperty(f, "value", { configurable: true, get() { return d.get.call(f) }, set(v) { seen = v; d.set.call(f, v) } });
      f.addEventListener("input", () => { if (d.get.call(f) !== seen) document.title = "got " + d.get.call(f) });
      </script>
      """)
    #expect(try await page.call("type", ["ref": try await page.ref("Name"), "text": "Gobinda"])["ok"] == true)
    #expect(try await page.js("return document.title") == "got Gobinda")
  }

  @Test func typingInARichTextBoxAndEnterInAForm() async throws {
    let page = await Page("""
      <div id="box" contenteditable role="textbox" aria-label="Message">old</div>
      <form onsubmit="document.title = 'sent ' + q.value; return false"><input id="q" aria-label="Query"><button>Go</button></form>
      """)
    #expect(try await page.call("type", ["ref": try await page.ref("Message"), "text": "new text"])["ok"] == true)
    #expect(try await page.js("return box.innerText") == "new text")
    #expect(try await page.call("type", ["ref": try await page.ref("Query"), "text": "hi", "submit": true])["ok"] == true)
    #expect(try await page.js("return document.title") == "sent hi")
  }

  @Test func clicksSelectsAndDisabledButtons() async throws {
    let page = await Page("""
      <button onclick="document.title = 'clicked'">Next</button><button disabled>Off</button>
      <select id="s" aria-label="Size" onchange="document.title = s.value"><option value="1">Small<option value="2">Large</select>
      """)
    #expect(try await page.call("click", ["ref": try await page.ref("Next")])["ok"] == true)
    #expect(try await page.js("return document.title") == "clicked")
    #expect(try await page.call("click", ["ref": try await page.ref("Off")])["disabled"] == true)
    #expect(try await page.call("select", ["ref": try await page.ref("Size"), "value": "Large"])["ok"] == true)
    #expect(try await page.js("return document.title") == "2")
    #expect(try await page.call("select", ["ref": try await page.ref("Size"), "value": "Huge"])["error"]?.string?.contains("Small") == true)
  }

  @Test func whatTheUserAllowedIsWhatGetsClicked() async throws {
    let page = await Page("<button id='b' onclick=\"document.title = 'clicked'\">Delete draft</button>")
    let ref = try await page.ref("Delete draft")
    let data = try JSONEncoder().encode(try facts(try await page.call("facts", ["ref": ref])))
    let shown = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(try await page.js("b.textContent = 'Delete everything'; return ''") == "")
    #expect(try await page.call("click", ["ref": ref, "expect": shown])["changed"] == true)
    #expect(try await page.js("return document.title") == "")
    _ = try await page.js("b.textContent = 'Delete draft'; return ''")
    #expect(try await page.call("click", ["ref": ref, "expect": shown])["ok"] == true)
    #expect(try await page.js("return document.title") == "clicked")
  }

  private func facts(_ value: JSONValue) throws -> WebElementFacts {
    try JSONDecoder().decode(WebElementFacts.self, from: Data(try #require(value["facts"]).text.utf8))
  }

  @Test func factsSayWhatAnElementIs() async throws {
    let page = await Page("""
      <form method="post"><input aria-label="Amount"><input name="cardnumber" aria-label="Number"><button>Pay now</button></form>
      <input type="password" aria-label="Password">
      """)
    let amount = try facts(try await page.call("facts", ["ref": try await page.ref("Amount")]))
    #expect(amount.formButton == "Pay now" && amount.inForm && amount.formPosts && !amount.card)
    #expect(amount.host == "example.com")
    #expect(BrowserGuard.reason(.type(submit: true), on: amount, url: URL(string: "https://example.com")) != nil)
    #expect(try facts(try await page.call("facts", ["ref": try await page.ref("Number")])).card)
    #expect(try facts(try await page.call("facts", ["ref": try await page.ref("Password")])).password)
    #expect(try facts(try await page.call("facts", ["ref": try await page.ref("Pay now")])).submits)
  }

  @Test func passwordsNeverComeBack() async throws {
    let page = await Page(#"<input type="password" value='p"w'>"#)
    let redacted = try await page.call("redact", ["text": #"{"a":"p\"w","b":1} p"w"#])["text"]?.string
    #expect(redacted == #"{"a":"•••","b":1} •••"#)
  }

  @Test func aPageCantReachTheScript() async throws {
    let page = await Page("<button>Next</button>")
    _ = try await page.snapshot()
    #expect(try await page.js("return typeof globalThis.__glanceClaude") == "undefined")
  }

  @Test func aLongPageIsCut() async throws {
    let page = await Page(String(repeating: "<p>\(String(repeating: "word ", count: 40))</p>", count: 400))
    let value = try await page.call("snapshot", ["tab": 1, "from": 1])
    #expect(value["truncated"] == true && (value["text"]?.string?.count ?? 0) <= 40_000)
  }

  @Test func aPageInNoWindowGivesAPicture() async throws {
    let page = await Page("<body style='background:#f00'>")
    let image = try await page.view.takeSnapshot(configuration: nil)
    #expect(image.size.width == 800 && image.tiffRepresentation != nil)
  }
}
