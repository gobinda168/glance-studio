import Foundation

/// The files and folders a reply names in its text, so that the ones that are there can be links.
public enum ReplyPaths {
  public enum Found: Sendable { case file, folder }

  private static let bare = try! NSRegularExpression(pattern: #"(?<![\w/:.~@\-])(?:~/|\.{0,2}/)?[\w@.+\-]+(?:/[\w@.+\-]+)*\.[A-Za-z][A-Za-z0-9]{0,7}(?::\d+(?::\d+)?)?(?![\w/])"#)

  /// By the words the reply uses for it, where each one leads. `roots` are the folders a relative path may start in. A name
  /// without a folder is also looked for in the folders the same reply names.
  public static func find(in markdown: String, roots: [String], look: (String) -> Found?) -> [String: URL] {
    let text = Blocks.split(markdown).filter { $0.kind != .code && $0.kind != .mermaid }.map(\.markdown).joined(separator: "\n")
    let codes = text.matches(of: /`([^`\n]+)`/).map { String($0.1) }
    let prose = text.replacing(/`[^`\n]+`/, with: "`").replacing(/\[[^\]\n]*\]\([^)\n]*\)/, with: "`")
    var links: [String: URL] = [:], folders: [String] = [], names: [String] = []
    for written in codes.filter(isPath) + mentions(prose).map({ String(prose[$0]) }) where links[written] == nil {
      let link = PathLinks.parse(written)
      for root in roots.isEmpty ? [nil] : roots.map(Optional.some) {
        guard let path = PathLinks.resolve(link.path, relativeTo: root), let found = look(path) else { continue }
        // Two parts at least: `docs` alone is more often a word than a folder.
        if found == .folder, !link.path.contains("/") { continue }
        links[written] = url(path, link, found)
        folders.append(found == .folder ? path : (path as NSString).deletingLastPathComponent)
        break
      }
      if links[written] == nil, !link.path.contains("/") { names.append(written) }
    }
    for written in names {
      let link = PathLinks.parse(written)
      if let path = folders.lazy.map({ $0 + "/" + link.path }).first(where: { look($0) == .file }) { links[written] = url(path, link, .file) }
    }
    return links
  }

  /// Where prose names a file.
  public static func mentions(_ prose: String) -> [Range<String.Index>] {
    bare.matches(in: prose, range: NSRange(prose.startIndex..., in: prose)).compactMap { Range($0.range, in: prose) }
  }

  /// Not every piece of code: a command, a function or `/clear` is none. A file has an ending, a folder a slash inside.
  static func isPath(_ code: String) -> Bool {
    guard code.count <= 400, !code.contains("://"), !code.hasPrefix("-"),
          code.hasPrefix("/") || code.hasPrefix("~/") || !code.contains(" ") else { return false }
    return code.dropFirst().contains("/") || code.wholeMatch(of: /.*\.[A-Za-z][A-Za-z0-9]{0,7}(:\d+)*/) != nil
  }

  private static func url(_ path: String, _ link: PathLink, _ found: Found) -> URL {
    let url = URL(fileURLWithPath: path, isDirectory: found == .folder)
    // `PathLinks.parse` reads it back.
    return link.line.flatMap { URL(string: url.absoluteString + "#L\($0)") } ?? url
  }
}
