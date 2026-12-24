import Foundation

/// Claude's reply as Claude Code draws it while it is still being written. The transcript only gets a text block once
/// the block is finished (a long reply lands 10–20 s after it started showing in the terminal), so the Glance view reads
/// the screen meanwhile and shows what's there until the transcript catches up.
public enum LiveReply {
  /// The prose block at the bottom of a screen: its lines without Claude Code's two-space indent, as wide as the screen.
  public struct Screen: Equatable, Sendable {
    public var lines: [String]
    /// The screen's width, which is where Claude Code wrapped the lines.
    public var width: Int
    /// The block's first line (the ⏺ one) is on screen; otherwise the start has scrolled off the top.
    public var startSeen: Bool

    public init(lines: [String], width: Int, startSeen: Bool) {
      self.lines = lines
      self.width = width
      self.startSeen = startSeen
    }
  }

  /// The last ⏺ block above Claude Code's input box, when it is prose. Nil when there's no input box in view (a dialog,
  /// the user scrolled back), when the newest block is a tool call, or when there is no reply yet.
  public static func parse(screen: String) -> Screen? {
    let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    // The input box: a ❯ line with a full-width rule right above it. The user's earlier prompts have no rule above.
    guard let input = lines.indices.last(where: { $0 > 0 && lines[$0].hasPrefix("❯") && isRule(lines[$0 - 1]) }) else { return nil }
    let top = input - 1
    let width = lines[top].count
    var block: [String] = []
    var startSeen = false
    var index = top - 1
    while index >= 0 {
      let line = lines[index]
      if let rest = markerText(line) {
        if isToolCall(rest, next: index + 1 < top ? lines[index + 1] : nil) { return nil }
        block.insert(rest, at: 0)
        startSeen = true
        break
      }
      // The user's own prompt with no reply under it yet.
      if line.hasPrefix("❯") { return nil }
      block.insert(line.hasPrefix("  ") ? String(line.dropFirst(2)) : line, at: 0)
      index -= 1
    }
    while let last = block.last, last.allSatisfy(\.isWhitespace) || isSpinner(last) { block.removeLast() }
    while let first = block.first, first.allSatisfy(\.isWhitespace) { block.removeFirst() }
    guard !block.isEmpty else { return nil }
    return Screen(lines: block, width: width, startSeen: startSeen)
  }

  /// A long reply scrolls its start off the top of the screen: the lines seen before are kept, and the new screen is
  /// stitched on where it overlaps them. With no overlap to find, the screen alone is what's known.
  public static func merge(_ kept: [String], _ next: Screen) -> [String] {
    guard !next.startSeen, !kept.isEmpty else { return next.lines }
    let probe = Array(next.lines.prefix(min(4, next.lines.count)))
    guard !probe.isEmpty, probe.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { return next.lines }
    var at = kept.count - probe.count
    while at >= 0 {
      if Array(kept[at..<at + probe.count]) == probe { return Array(kept[..<at]) + next.lines }
      at -= 1
    }
    return next.lines
  }

  /// The lines as text: a line Claude Code wrapped joins the next one again (it was cut because the next word didn't
  /// fit), blank lines stay paragraph breaks, and everything else keeps its own line.
  public static func text(_ lines: [String], width: Int) -> String {
    var out = ""
    var previous: String?
    for line in lines {
      if let previous {
        let next = line.trimmingCharacters(in: .whitespaces)
        let firstWord = next.split(separator: " ").first.map(String.init) ?? ""
        let startsItem = next.hasPrefix("•") || next.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil
        let wrapped = !previous.isEmpty && !next.isEmpty && !line.hasPrefix(" ") && !startsItem
          && previous.count + 2 + 1 + firstWord.count > width
        out += wrapped ? " " : "\n"
      }
      out += line
      previous = line.trimmingCharacters(in: .whitespaces).isEmpty ? "" : line
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Whether the transcript already has this reply: its first words match the newest prose of the turn. Markdown marks,
  /// bullets and spacing don't count (the screen shows the reply rendered, the transcript as written).
  public static func landed(_ preview: String, prose: String?) -> Bool {
    guard let prose else { return false }
    let shown = letters(preview), written = letters(prose)
    let probe = String(shown.prefix(60))
    return !probe.isEmpty && written.hasPrefix(probe)
  }

  // MARK: Pieces

  private static let markers: [Character] = ["⏺", "●"]

  /// The text after a ⏺ (● on some systems) at the start of a line.
  private static func markerText(_ line: String) -> String? {
    guard let first = line.first, markers.contains(first) else { return nil }
    return line.dropFirst().trimmingCharacters(in: .whitespaces)
  }

  /// `Bash(ls)`, `Read(file)`, `mcp__x__y(…)`, or anything with a ⎿ result under it.
  private static func isToolCall(_ text: String, next: String?) -> Bool {
    if let next, next.trimmingCharacters(in: .whitespaces).hasPrefix("⎿") { return true }
    return text.range(of: #"^[A-Za-z][\w.:-]*\("#, options: .regularExpression) != nil
  }

  private static func isRule(_ line: String) -> Bool {
    line.count >= 10 && line.allSatisfy { $0 == "─" }
  }

  /// Claude Code's working line, "✻ Moonwalking…" or "· Tinkering… (3s · thinking)".
  private static func isSpinner(_ line: String) -> Bool {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard let first = trimmed.unicodeScalars.first, !CharacterSet.alphanumerics.contains(first) else { return false }
    return trimmed.range(of: #"^\S\s+\S+…"#, options: .regularExpression) != nil
  }

  private static func letters(_ text: String) -> String {
    String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
  }
}

/// The questions Claude ends a reply with ("Should I send it to your self-DM first, or will you post it?"), so the
/// composer can offer to answer them. Only the reply's last two paragraphs count: a question in the middle of an
/// explanation is usually rhetorical.
public enum ReplyQuestions {
  public static let limit = 3

  public static func find(in markdown: String) -> [String] {
    var paragraphs: [[String]] = [[]]
    var fenced = false
    for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("```") || line.hasPrefix("~~~") { fenced.toggle(); continue }
      if fenced { continue }
      if line.isEmpty {
        if !(paragraphs.last?.isEmpty ?? true) { paragraphs.append([]) }
      } else {
        paragraphs[paragraphs.count - 1].append(line)
      }
    }
    let tail = paragraphs.filter { !$0.isEmpty }.suffix(2)
    var found: [String] = []
    for line in tail.joined() {
      for sentence in sentences(plain(line)) where sentence.hasSuffix("?") {
        guard sentence.split(separator: " ").count >= 3, !found.contains(sentence) else { continue }
        found.append(sentence)
      }
    }
    return Array(found.suffix(limit))
  }

  /// A line without its list marker, heading marks, emphasis or code ticks.
  private static func plain(_ line: String) -> String {
    var text = line
    text = text.replacingOccurrences(of: #"^(#{1,6}\s+|>\s*|[-*+]\s+|\d+[.)]\s+)"#, with: "", options: .regularExpression)
    for mark in ["**", "__", "`"] { text = text.replacingOccurrences(of: mark, with: "") }
    return text.trimmingCharacters(in: .whitespaces)
  }

  private static func sentences(_ line: String) -> [String] {
    var out: [String] = [], current = ""
    let characters = Array(line)
    for (i, character) in characters.enumerated() {
      current.append(character)
      let ends = character == "?" || character == "!" || character == "."
      let next = i + 1 < characters.count ? characters[i + 1] : nil
      if ends, next == nil || next == " " {
        let sentence = current.trimmingCharacters(in: .whitespaces)
        if !sentence.isEmpty { out.append(sentence) }
        current = ""
      }
    }
    let rest = current.trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty { out.append(rest) }
    return out
  }
}
