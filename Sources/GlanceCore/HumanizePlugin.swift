/// The Claude Code plugins that bring Glance's response styles to a Studio terminal (spec 2026-10-11-humanize-summaries-design.md,
/// "Amendments"): the style file as a plugin output style with `force-for-plugin`, so a `claude` started there uses it
/// with no `/output-style` step. One plugin a style, as both would be forced. Studio writes them to Caches at launch; a surface
/// loads the one its Response style names.
public enum HumanizePlugin {
  /// The plugin's name; nil for Claude's own voice, which needs none.
  public static func name(_ style: ResponseStyle) -> String? {
    switch style {
    case .claudeDefault: nil
    case .humanize: "glance-humanize"
    case .short: "glance-short"
    }
  }

  /// Relative path → contents.
  public static func files(_ style: ResponseStyle, markdown: String) -> [String: String] {
    guard let name = name(style) else { return [:] }
    return [".claude-plugin/plugin.json":
              #"{"name":"\#(name)","version":"1.0.0","description":"\#(style.name): a Glance Studio response style"}"#,
            "output-styles/\(style.rawValue).md": forced(markdown)]
  }

  /// The style with `force-for-plugin: true` as its first front-matter field.
  static func forced(_ markdown: String) -> String {
    guard markdown.hasPrefix("---\n") else { return markdown }
    return "---\nforce-for-plugin: true\n" + markdown.dropFirst(4)
  }
}
