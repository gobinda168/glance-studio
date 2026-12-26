import Foundation

/// What Claude is writing, as glance-replies posts it to `EventServer` (`POST /live`): the whole text of one step so far.
public struct LiveWords: Equatable, Sendable, Decodable {
  public var session: String
  /// The step of the turn: a new one starts after each round of tools.
  public var step: Int
  public var text: String
  /// The step's last post.
  public var done: Bool
  /// The tool Claude is writing the call of, with the one argument that names what it is for. An edit takes seconds to write
  /// and no time to run, so this is when the page can say it.
  public var tool: Tool?

  public struct Tool: Equatable, Sendable, Decodable {
    public var name: String
    public var input: [String: String]
    public init(name: String, input: [String: String] = [:]) { self.name = name; self.input = input }

    /// As the row it will be.
    public func row(root: String?) -> TimelineRow {
      TimelineRow(id: "live", kind: .tool(name: name, kind: SessionTimeline.kind(name, input, root: root), result: nil, denied: false), time: nil, parent: nil)
    }
  }

  public init(session: String, step: Int, text: String, done: Bool, tool: Tool? = nil) {
    self.session = session; self.step = step; self.text = text; self.done = done; self.tool = tool
  }

  /// Words with a tool after them say what comes next. Without one they are the answer, as far as anyone can tell.
  public var isAnswer: Bool { tool == nil }

  /// The transcript has these words now, so its row takes their place. A step can hold several texts, each a row of its own.
  /// `newest`: the turn's newest prose. A last post that got lost is made up for by the row that starts with what did come.
  public func landed(_ newest: String?) -> Bool {
    guard let newest = newest?.trimmingCharacters(in: .whitespacesAndNewlines), !newest.isEmpty else { return false }
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return done ? text.hasSuffix(newest) : newest.hasPrefix(text)
  }

  /// What the page draws of them; nil while nothing can stand yet.
  public var shown: String? { done ? text : LiveDraft.ready(text) }
}

/// The part of a text still being written that can be drawn as it will stay: nothing shows twice in two ways, so nothing on
/// the page moves (spec 2026-12-25-hyperviz-live-page-design.md §1).
public enum LiveDraft {
  /// Nil until something stands after the first sentence, or it is too long for a headline: what was said before stays until
  /// then. A lone sentence may be a note between two steps, which is drawn smaller.
  public static func ready(_ markdown: String) -> String? {
    var lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    let fence = openFence(lines)
    if let fence, held.contains(fence.lang) || fence.line == lines.count - 1 {
      lines.removeSubrange(fence.line...)
    } else if fence == nil, let last = lines.popLast() {
      // A table is one from its second line on, and grows by whole rows.
      let isRow = last.trimmingCharacters(in: .whitespaces).hasPrefix("|"), rows = tableRows(lines)
      if rows == 1, isRow || last.isEmpty { lines.removeLast() }
      lines.append(isRow ? "" : line(last) ?? "")
    }
    let text = lines.joined(separator: "\n")
    let blocks = Blocks.split(text)
    guard let first = blocks.first else { return nil }
    if blocks.count == 1, first.kind == .paragraph, CalmTurns.hasHeadline(blocks),
       markdown.drop(while: \.isWhitespace).dropFirst(first.markdown.count).allSatisfy(\.isWhitespace) { return nil }
    return text
  }

  /// Drawn once they are closed: a half diagram is another diagram.
  private static let held: Set<String> = ["flow", "options", "suggest", "mermaid"]

  private static func openFence(_ lines: [String]) -> (line: Int, lang: String)? {
    var open: (line: Int, mark: String, lang: String)?
    for (index, line) in lines.enumerated() {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if let mark = open?.mark {
        if trimmed.hasPrefix(mark), trimmed.allSatisfy({ $0 == mark.first }) { open = nil }
      } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
        let mark = String(trimmed.prefix { $0 == trimmed.first })
        open = (index, mark, trimmed.dropFirst(mark.count).trimmingCharacters(in: .whitespaces).lowercased())
      }
    }
    return open.map { ($0.line, $0.lang) }
  }

  private static func tableRows(_ lines: [String]) -> Int {
    lines.reversed().prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }.count
  }

  /// The line being written up to a mark that is still open, or nil while it may become something else.
  private static func line(_ line: String) -> String? {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { return line }
    // A list item, a fence, a rule or a heading that has only its mark; a file until its sentence ends.
    if trimmed.wholeMatch(of: /[-*+]|\d+[.)]?|`{1,3}\w*|~{1,3}\w*|#{1,6}|[-*_]{1,3}/) != nil { return nil }
    if ReplyFile(line: line) != nil || trimmed.wholeMatch(of: /[-*]\s+(\*|\*\*[^*]*(\*\*?:?\s*)?)?(`[^`]*)?/) != nil { return nil }
    var end = line.endIndex
    for mark in ["`", "**"] where line.components(separatedBy: mark).count.isMultiple(of: 2) {
      end = min(end, line.range(of: mark, options: .backwards)!.lowerBound)
    }
    if let link = line.firstMatch(of: /\[[^\]]*$|\[[^\]]*\](?:\([^)]*)?$/) { end = min(end, link.range.lowerBound) }
    // One star of the two that open bold.
    if line.hasSuffix("*"), !line.hasSuffix("**") { end = min(end, line.index(before: line.endIndex)) }
    return String(line[..<end])
  }
}
