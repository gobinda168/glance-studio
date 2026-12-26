import Foundation

/// A file Claude made for the user, on a line of its own: "- **Narrator:** `/path/a.mp3` The liveliest one." (styles/short.md).
public struct ReplyFile: Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case sound, video, document }
  /// "" when Claude gave it none.
  public var label: String
  /// As written: `PathLinks.resolve` finds the file.
  public var path: String
  public var note: String
  public var kind: Kind

  public var name: String { (path as NSString).lastPathComponent }
  /// What the row is called.
  public var title: String { label.isEmpty ? name : label }

  static let sounds: Set<String> = ["mp3", "m4a", "wav", "aac", "aiff", "aif", "flac", "caf"]
  static let videos: Set<String> = ["mp4", "mov", "m4v"]
  static let documents: Set<String> = ["pdf", "html", "htm", "md", "markdown", "csv", "tsv", "xlsx", "xls", "docx", "doc", "pptx", "ppt", "key", "numbers", "pages", "rtf", "epub", "webm"]

  public static func kind(ofPath path: String) -> Kind? {
    let ext = (path as NSString).pathExtension.lowercased()
    return sounds.contains(ext) ? .sound : videos.contains(ext) ? .video : documents.contains(ext) ? .document : nil
  }

  public init(label: String, path: String, note: String, kind: Kind) { self.label = label; self.path = path; self.note = note; self.kind = kind }

  /// Nil for a list item that is not a file. A document needs its name in bold: a list of files Claude worked on stays a list.
  public init?(line: String) {
    guard let match = line.wholeMatch(of: /\s*[-*]\s+(?:\*\*([^*]+?):?\*\*:?\s*)?`([^`]+)`\s*(.*)/),
          let kind = Self.kind(ofPath: String(match.2)), match.1 != nil || kind != .document else { return nil }
    self.init(label: match.1.map(String.init) ?? "", path: String(match.2), note: Self.tidy(String(match.3)), kind: kind)
  }

  /// "is 1:41, twelve sessions" → "Twelve sessions": the row shows the length itself.
  static func tidy(_ text: String) -> String {
    let rest = text.replacing(/^[-–—:,(\s]+/, with: "").replacing(/^\d{1,2}:\d\d[,;.:]?\s+/, with: "").replacing(/^(is|are)\s+/, with: "")
    return rest.prefix(1).uppercased() + rest.dropFirst()
  }
}

/// A reply as Hyperviz draws it and Listen reads it: Markdown blocks, and the files among them.
public enum ReplyPart: Equatable, Sendable {
  case block(Block)
  case file(ReplyFile)

  public static func split(_ markdown: String) -> [ReplyPart] {
    Blocks.split(markdown).flatMap { block -> [ReplyPart] in
      guard block.kind == .list else { return [.block(block)] }
      var parts: [ReplyPart] = [], rest: [String] = []
      func flush() {
        if !rest.isEmpty { parts.append(.block(Block(kind: .list, markdown: rest.joined(separator: "\n")))); rest = [] }
      }
      for line in block.markdown.components(separatedBy: "\n") {
        if let file = ReplyFile(line: line) { flush(); parts.append(.file(file)) } else { rest.append(line) }
      }
      flush()
      return parts
    }
  }

  /// What Listen says: of a file its name and its sentence, never the path. Nil for what isn't read (code, drawings, tables).
  public var spoken: String? {
    switch self {
    case .block(let block): Speech.text(for: block)
    case .file(let file): Speech.text(for: Block(kind: .paragraph, markdown: file.note.isEmpty ? file.title + "." : "\(file.title): \(file.note)"))
    }
  }
}
