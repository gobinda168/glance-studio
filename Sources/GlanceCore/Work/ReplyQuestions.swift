import Foundation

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
