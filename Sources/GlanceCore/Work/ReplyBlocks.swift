import Foundation

/// The two drawings a short reply can hold (styles/short.md; spec 2026-12-24-calm-hyperviz-design.md §A), each a fenced block that also
/// reads well as text. One that doesn't fit is nil, and shows as the code block Claude wrote: nothing is dropped.

/// ```flow: a row a line, "Now: Tab A refreshes → Both stay in ✓".
public struct ReplyFlow: Equatable, Sendable {
  public enum End: Equatable, Sendable { case none, good, bad }
  public struct Box: Equatable, Sendable {
    public var text: String, end: End
    public init(text: String, end: End = .none) { self.text = text; self.end = end }
  }
  public struct Row: Equatable, Sendable {
    public var name: String, boxes: [Box]
    public init(name: String, boxes: [Box]) { self.name = name; self.boxes = boxes }
  }
  public var rows: [Row]

  public init?(_ text: String) {
    var rows: [Row] = []
    for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
      var parts = line.replacingOccurrences(of: "->", with: "→").components(separatedBy: "→").map { $0.trimmingCharacters(in: .whitespaces) }
      guard (2...5).contains(parts.count) else { return nil }
      var name = ""
      if let colon = parts[0].range(of: ": "), parts[0].distance(from: parts[0].startIndex, to: colon.lowerBound) <= 20 {
        name = String(parts[0][..<colon.lowerBound])
        parts[0] = parts[0][colon.upperBound...].trimmingCharacters(in: .whitespaces)
      }
      let boxes = parts.map(Self.box)
      guard boxes.allSatisfy({ !$0.text.isEmpty }) else { return nil }
      rows.append(Row(name: name, boxes: boxes))
    }
    guard (1...4).contains(rows.count) else { return nil }
    self.rows = rows
  }

  private static func box(_ text: String) -> Box {
    let end: End = switch text.last { case "✓", "✔", "✅": .good; case "✗", "✘", "❌": .bad; default: .none }
    return Box(text: end == .none ? text : text.dropLast().trimmingCharacters(in: .whitespaces), end: end)
  }
}

/// ```options: a question, then "* name (my pick)", "+ for" and "- against".
public struct ReplyOptions: Equatable, Sendable {
  public struct Choice: Equatable, Sendable {
    public var name: String, isPick: Bool, pros: [String], cons: [String]
    public init(name: String, isPick: Bool, pros: [String], cons: [String]) { self.name = name; self.isPick = isPick; self.pros = pros; self.cons = cons }
  }
  /// "" when Claude put it in the text above.
  public var question: String
  public var choices: [Choice]

  public init?(_ text: String) {
    var question = "", choices: [Choice] = []
    for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
      let rest = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
      switch line.prefix(2) {
      case "* ":
        let pick = rest.range(of: "(my pick)", options: [.caseInsensitive, .backwards])
        choices.append(Choice(name: pick.map { rest.replacingCharacters(in: $0, with: "").trimmingCharacters(in: .whitespaces) } ?? rest,
                              isPick: pick != nil, pros: [], cons: []))
      case "+ " where !choices.isEmpty: choices[choices.count - 1].pros.append(rest)
      case "- " where !choices.isEmpty: choices[choices.count - 1].cons.append(rest)
      default:
        guard question.isEmpty, choices.isEmpty, !line.hasPrefix("+ "), !line.hasPrefix("- ") else { return nil }
        question = line
      }
    }
    guard (2...4).contains(choices.count), choices.allSatisfy({ !$0.name.isEmpty }) else { return nil }
    self.question = question
    self.choices = choices
  }

  /// The first choice a reply puts to the user.
  public static func first(in markdown: String) -> ReplyOptions? {
    Blocks.split(markdown).lazy.filter { $0.kind == .code && $0.lang == "options" }.compactMap { ReplyOptions($0.markdown) }.first
  }
}
