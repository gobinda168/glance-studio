import Foundation

/// A pipe table read for drawing: every row is as wide as the header.
public struct MarkdownTable: Equatable, Sendable {
  public enum Side: Sendable { case leading, center, trailing }

  public let header: [String]
  public let sides: [Side]
  public let rows: [[String]]

  /// nil without the `|---|` row under the header: those lines are only text (or a table still being written).
  public init?(_ markdown: String) {
    let lines = markdown.split(separator: "\n").map { Self.cells(String($0)) }
    guard lines.count > 1, lines[0].count == lines[1].count,
          lines[1].allSatisfy({ $0.wholeMatch(of: #/:?-+:?/#) != nil }) else { return nil }
    let width = lines[0].count
    header = lines[0]
    sides = lines[1].map { $0.hasSuffix(":") ? ($0.hasPrefix(":") ? .center : .trailing) : .leading }
    rows = lines.dropFirst(2).map { Array(($0 + Array(repeating: "", count: width)).prefix(width)) }
  }

  /// A line's cells: split at each `|` but `\|`, the outer ones dropped, `<br>` a line break.
  private static func cells(_ line: String) -> [String] {
    var line = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "\u{1F}")
    if line.hasPrefix("|") { line.removeFirst() }
    if line.hasSuffix("|") { line.removeLast() }
    return line.components(separatedBy: "|").map {
      $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{1F}", with: "|")
        .replacingOccurrences(of: #"\s*<br\s*/?>\s*"#, with: "\n", options: .regularExpression)
    }
  }
}

/// A list block's items, read for drawing.
public enum MarkdownList {
  public struct Item: Equatable, Sendable {
    /// Two spaces a level.
    public var depth: Int
    /// The number as written, or "•".
    public var marker: String
    public var text: String
    /// A task's box ("- [x] …"): ticked or not; nil for a plain item.
    public var done: Bool?
    /// What stands under the text inside the item (code, a table, a second paragraph), as Markdown of its own.
    public var rest = ""
  }

  /// A line that isn't an item continues the one before.
  public static func items(_ markdown: String) -> [Item] {
    var items: [Item] = []
    var fence: String?
    /// The column the last item's text starts at: what its own blocks are indented by.
    var column = 0
    var afterBlank = false
    for line in markdown.components(separatedBy: "\n") {
      let indent = line.prefix(while: { $0 == " " }).count
      let words = line.trimmingCharacters(in: .whitespaces)
      if fence == nil, let match = line.dropFirst(indent).wholeMatch(of: #/([-*+]|\d+[.)])(\s+)(.*)/#) {
        column = indent + match.1.count + match.2.count
        let task = match.3.wholeMatch(of: #/\[([ xX])\]\s+(.*)/#)
        items.append(Item(depth: indent / 2, marker: match.1.first?.isNumber == true ? String(match.1) : "•",
                          text: String(task?.2 ?? match.3), done: task.map { $0.1 != " " }))
        afterBlank = false
      } else if let last = items.indices.last {
        let opens = fence == nil ? Blocks.fenceMarker(words) : nil
        if fence == nil, words.isEmpty {
          afterBlank = true
          if !items[last].rest.isEmpty { items[last].rest += "\n" }
        } else if fence != nil || opens != nil || afterBlank || !items[last].rest.isEmpty || !Blocks.startsParagraphContinuation(line) {
          items[last].rest += (items[last].rest.isEmpty ? "" : "\n") + line.dropFirst(min(indent, column))
        } else {
          items[last].text += " " + words
        }
        if let open = fence, Blocks.closesFence(line, open) { fence = nil } else if let opens { fence = opens }
      }
    }
    for index in items.indices { items[index].rest = items[index].rest.trimmingCharacters(in: .newlines) }
    return items
  }
}
