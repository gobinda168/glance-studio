import Foundation
import Testing
@testable import GlanceCore

@Suite struct WebToolsTests {
  private func parse(_ name: String, _ args: JSONValue) -> Result<ChannelCall, ChannelTools.Failure> {
    ChannelTools.parse(name: name, arguments: args, assistant: false)
  }

  @Test func callsAreChecked() {
    #expect(parse("web_open", ["url": "https://a.com/x"]) == .success(.web(.open(URL(string: "https://a.com/x")!, newTab: false))))
    for url in ["file:///etc/passwd", "webkit-extension://abc/popup.html", "about:blank", "a.com", "javascript:alert(1)"] {
      #expect(parse("web_open", ["url": .string(url)]) == .failure(.init("url must be a full http:// or https:// address.")))
    }
    #expect(parse("web_click", ["ref": "3.12"]) == .success(.web(.click(WebRef(tab: 3, number: 12), confirm: nil))))
    #expect(parse("web_click", ["ref": "[3.12]"]) == .success(.web(.click(WebRef(tab: 3, number: 12), confirm: nil))))
    #expect(parse("web_click", ["ref": "12"]) == .failure(.init("ref must look like 3.12, from web_snapshot.")))
    #expect(parse("web_click", [:]) == .failure(.init("ref is required.")))
    #expect(parse("web_type", ["ref": "1.1", "text": " "])
      == .success(.web(.type(WebRef(tab: 1, number: 1), text: " ", submit: false, confirm: nil))))
    #expect(parse("web_key", ["key": "Meta+Enter"]) == .success(.web(.key("Meta+Enter", tab: nil, confirm: nil))))
    if case .success = parse("web_key", ["key": "a"]) { Issue.record("letters go through web_type") }
    #expect(parse("web_wait", ["text": "Done", "timeout": 5]) == .success(.web(.wait(tab: nil, .text("Done"), seconds: 5))))
    #expect(parse("web_wait", [:]) == .success(.web(.wait(tab: nil, .idle, seconds: 10))))
  }

  private let site = URL(string: "https://github.com/a/b")!

  private func facts(_ role: String, _ name: String = "", _ change: (inout WebElementFacts) -> Void = { _ in }) -> WebElementFacts {
    var facts = WebElementFacts()
    facts.role = role
    facts.name = name
    change(&facts)
    return facts
  }

  @Test func whatCantBeTakenBackNeedsAYes() {
    let asks: [(BrowserGuard.Action, WebElementFacts)] = [
      (.click, facts("button", "Merge pull request")), (.click, facts("button", "Delete…")),
      (.click, facts("menuitem", "Remove from list")), (.click, facts("button", "PLACE  ORDER")),
      (.click, facts("button") { $0.submits = true }),
      (.type(submit: false), facts("input", "Password") { $0.password = true }),
      (.type(submit: false), facts("input", "Card") { $0.card = true }),
      (.type(submit: true), facts("textbox", "Message") { $0.multiline = true }),
      (.type(submit: true), facts("input", "Amount") { $0.inForm = true; $0.formButton = "Pay now" }),
      (.key("Enter"), facts("button", "Send")), (.key("Space"), facts("button", "Send")),
      (.key("Meta+Enter"), facts("textbox", "Reply") { $0.multiline = true }),
      (.key("Enter"), facts("input") { $0.inForm = true; $0.formPosts = true }),
    ]
    for (action, facts) in asks {
      #expect(BrowserGuard.reason(action, on: facts, url: site) != nil, "\(action) \(facts.name)")
      #expect(BrowserGuard.reason(action, on: facts, url: URL(string: "http://localhost:3000/x")) == nil)
    }
  }

  @Test func ordinaryStepsDont() {
    let free: [(BrowserGuard.Action, WebElementFacts)] = [
      (.click, facts("button", "Next")), (.click, facts("link", "Post archive")), (.click, facts("button", "Display settings")),
      (.type(submit: false), facts("textbox", "Message") { $0.multiline = true }),
      (.type(submit: true), facts("input", "Search") { $0.inForm = true; $0.formButton = "Search" }),
      (.key("Escape"), facts("button", "Send")), (.key("Space"), facts("input", "Search")),
    ]
    for (action, facts) in free { #expect(BrowserGuard.reason(action, on: facts, url: site) == nil, "\(action) \(facts.name)") }
  }

  @Test func aLookalikeHostIsntLocal() {
    #expect(BrowserGuard.reason(.click, on: facts("button", "Send"), url: URL(string: "https://localhost.evil.com")) != nil)
  }

  @Test func aPictureResultIsImageContent() {
    let result = MCP.toolResult(["picture": ["data": "QUJD", "mimeType": "image/jpeg"], "text": "GitHub"])
    #expect(result["content"]?.array == [["type": "image", "data": "QUJD", "mimeType": "image/jpeg"],
                                         ["type": "text", "text": "GitHub"]])
  }

  @Test func browserStepsFoldIntoOneLine() {
    func line(_ id: String, _ tool: String, _ input: String) -> String {
      #"{"type":"assistant","uuid":"u\#(id)","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(tool)","input":\#(input)}]}}"#
    }
    var timeline = SessionTimeline(root: nil)
    timeline.ingest(lines: [
      line("a", "mcp__glance__web_open", #"{"url":"https://a.com"}"#),
      line("b", "mcp__glance__web_click", #"{"ref":"1.2"}"#),
      line("c", "mcp__glance-browser__browser_click", #"{"element":"Next"}"#),
      line("d", "mcp__glance__web_screenshot", "{}"),
      #"{"type":"user","uuid":"r","message":{"content":[{"type":"tool_result","tool_use_id":"d","content":[{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"QUJD"}}]}]}}"#,
    ])
    let blocks = TimelineLayout.blocks(timeline.rows)
    guard blocks.count == 1, case .group(_, let label, let rows) = blocks[0] else { Issue.record("not one line"); return }
    #expect(label == "Opened, clicked 2 times, captured the page")
    #expect(TimelineLayout.pictures(rows).map(\.row) == ["d"])
  }

  @Test func typedTextStaysOutOfTheChat() {
    #expect(BrowserSteps.detail(["ref": "1.2", "text": "hunter2"]) == "1.2")
    #expect(BrowserSteps.did("mcp__glance__nudge") == nil)
  }
}
