import Foundation
import Testing
@testable import GlanceCore

/// Both would be forced, so each is a plugin of its own and a terminal loads one.
@Test func shortIsAPluginOfItsOwn() throws {
  let files = HumanizePlugin.files(.short, markdown: "---\nname: Glance Short\n---\n\nBody\n")
  #expect(files["output-styles/short.md"]?.hasPrefix("---\nforce-for-plugin: true\nname: Glance Short\n") == true)
  let json = try JSONSerialization.jsonObject(with: Data(try #require(files[".claude-plugin/plugin.json"]).utf8)) as? [String: Any]
  #expect(json?["name"] as? String == "glance-short" && files.count == 2)
}

/// What the style shows Claude is what Hyperviz can draw.
@Test func theStylesOwnExamplesAreDrawn() throws {
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let style = try String(contentsOf: root.appendingPathComponent("styles/short.md"), encoding: .utf8)
  let lines = style.components(separatedBy: "\n").filter { $0.hasPrefix("- **") }.joined(separator: "\n")
  let files = ReplyPart.split(lines).compactMap { if case .file(let file) = $0 { file.kind } else { nil } }
  #expect(files == [.sound, .document])
  let blocks = Blocks.split(style).filter { $0.kind == .code }
  #expect(blocks.contains { $0.lang == "flow" && ReplyFlow($0.markdown) != nil })
  #expect(blocks.contains { $0.lang == "options" && ReplyOptions($0.markdown) != nil })
}

@Test func thePluginForcesTheStyle() throws {
  let files = HumanizePlugin.files(.humanize, markdown: "---\nname: Glance Humanize\nkeep-coding-instructions: true\n---\n\nBody\n")
  #expect(Set(files.keys) == [".claude-plugin/plugin.json", "output-styles/humanize.md"])
  #expect(files["output-styles/humanize.md"] == "---\nforce-for-plugin: true\nname: Glance Humanize\nkeep-coding-instructions: true\n---\n\nBody\n")
  let manifest = try #require(files[".claude-plugin/plugin.json"])
  let json = try JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any]
  #expect(json?["name"] as? String == "glance-humanize")
}
