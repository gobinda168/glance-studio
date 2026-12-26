import Foundation

/// How a file from this Mac shows in the side panel (spec 2026-12-25-hyperviz-live-page-design.md §4). Nil for what opens
/// elsewhere: code in Razor Code, pictures in the popup, sounds in the reply.
public enum PanelFile: Equatable, Sendable {
  case pdf, web, markdown, video, quickLook

  public init?(path: String) {
    if ReplyFile.kind(ofPath: path) == .video { self = .video; return }
    switch (path as NSString).pathExtension.lowercased() {
    case "pdf": self = .pdf
    case "html", "htm", "webm": self = .web
    case "md", "markdown": self = .markdown
    case "csv", "tsv", "docx", "doc", "xlsx", "xls", "pptx", "ppt", "key", "numbers", "pages", "rtf", "epub": self = .quickLook
    default: return nil
    }
  }

  /// Text Razor Code can edit.
  public static func isEditable(_ path: String) -> Bool {
    ["html", "htm", "md", "markdown", "csv", "tsv"].contains((path as NSString).pathExtension.lowercased())
  }

  /// The folder as the panel's bar names it: from the project's root inside one, else from the home folder.
  public static func folderLabel(_ path: String, root: String, home: String = NSHomeDirectory()) -> String {
    let folder = (path as NSString).deletingLastPathComponent
    if let inside = PathLinks.relative(folder, inRoot: root) { return inside }
    return folder == home ? "~" : PathLinks.relative(folder, inRoot: home).map { "~/" + $0 } ?? folder
  }
}
