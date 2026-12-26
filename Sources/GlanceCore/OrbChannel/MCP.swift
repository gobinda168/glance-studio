import Foundation

/// The MCP side of `glance mcp` (spec 2026-10-09-orb-channel-design.md, "What Claude Code gives us"): JSON-RPC 2.0, one
/// message per line on stdin/stdout. Claude Code is the client; Glance answers `initialize`, `tools/list` and
/// `tools/call`, and sends the channel notifications.
public enum MCP {
  public static let protocolVersion = "2025-06-18"
  public static let supportedVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]
  /// Glance → session: a message from the user (needs the session launched with the channel flag).
  public static let channelMethod = "notifications/claude/channel"
  /// Session → Glance: a permission prompt the user may answer from the orb.
  public static let permissionRequestMethod = "notifications/claude/channel/permission_request"
  /// Glance → session: the user's verdict on a permission prompt.
  public static let permissionVerdictMethod = "notifications/claude/channel/permission"

  public enum Incoming: Equatable, Sendable {
    case request(id: JSONValue, method: String, params: JSONValue)
    case notification(method: String, params: JSONValue)
    /// A reply to something Glance sent; Glance sends no requests, so these are ignored.
    case response(id: JSONValue)
    case invalid
  }

  public static func parse(_ line: String) -> Incoming {
    guard let message = JSONValue.parse(line), let object = message.object, object["jsonrpc"] == "2.0" else {
      return .invalid
    }
    let params = object["params"] ?? [:]
    switch (object["method"]?.string, object["id"]) {
    case (let method?, let id?) where id != .null: return .request(id: id, method: method, params: params)
    case (let method?, _): return .notification(method: method, params: params)
    case (nil, let id?): return .response(id: id)
    default: return .invalid
    }
  }

  public static func result(id: JSONValue, _ result: JSONValue) -> String {
    JSONValue.object(["jsonrpc": "2.0", "id": id, "result": result]).text
  }

  public static func error(id: JSONValue, code: Int, message: String) -> String {
    JSONValue.object(["jsonrpc": "2.0", "id": id,
                      "error": ["code": .number(Double(code)), "message": .string(message)]]).text
  }

  public static func notification(method: String, params: JSONValue) -> String {
    JSONValue.object(["jsonrpc": "2.0", "method": .string(method), "params": params]).text
  }

  /// The client's version when Glance speaks it, else Glance's newest. `memory`: the shared memory is on, and what to
  /// do with it comes first.
  public static func initializeResult(clientVersion: String?, serverVersion: String, memory: Bool = false) -> JSONValue {
    let version = clientVersion.flatMap { supportedVersions.contains($0) ? $0 : nil } ?? protocolVersion
    return [
      "protocolVersion": .string(version),
      "capabilities": ["tools": [:], "experimental": ["claude/channel": [:], "claude/channel/permission": [:]]],
      "serverInfo": ["name": "glance", "version": .string(serverVersion)],
      "instructions": .string((memory ? MemoryTools.instructions + "\n\n" : "") + instructions),
    ]
  }

  /// A tool's answer: one text block (a JSON value as its text; a plain string as itself).
  /// The key of a result that carries a picture: `{"picture": {"data", "mimeType"}, "text"}`.
  public static let picture = "picture"

  public static func toolResult(_ value: JSONValue, isError: Bool = false) -> JSONValue {
    if let picture = value[picture], let data = picture["data"], let type = picture["mimeType"] {
      return ["content": [["type": "image", "data": data, "mimeType": type],
                          ["type": "text", "text": value["text"] ?? ""]], "isError": .bool(isError)]
    }
    return ["content": [["type": "text", "text": .string(value.string ?? value.text)]], "isError": .bool(isError)]
  }

  /// What Claude reads about the server: when to use each tool.
  public static let instructions = """
    Glance is the user's Mac companion. These tools reach the user even when they aren't watching this terminal: \
    cards at the top of their screen, the glowing orb, and Glance's voice. Use ask when you're blocked on a decision \
    and the user may be away; it waits for their answer (a click, typed text, or speech) and returns it. If it \
    returns status "pending", carry on with other work and call check_answer later. Use status during long tasks \
    (working, then done or error). Use nudge when something finishes or fails and the user should know; give it \
    actions only when you'll act on the choice. Use tell when the user asked to be told something ("let me know \
    when the build is done"): it opens Glance's card beside the orb with your markdown and reads it aloud; keep nudge \
    for alerts. Use speak sparingly, for one or two sentences worth hearing. \
    The user's to-dos and notes live in Glance: when they ask you to add something to their to-dos or notes, use \
    add_todo or add_note (todos and notes read them; complete_todo and append_to_note change one). \
    For anything in a browser, use the web_* tools by default when you have them: the user's own signed-in browser \
    beside this terminal. Use the glance-browser server only when you don't have them, or the task needs Chromium: \
    Playwright tests, recordings and proof, an exact window size, a clean profile, or something web_* can't do. \
    Messages from the user can arrive as <channel source="glance"> events: treat them as the user's own words.
    """
}
