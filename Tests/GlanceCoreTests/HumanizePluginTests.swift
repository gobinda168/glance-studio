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

@Test func thePluginForcesTheStyle() throws {
  let files = HumanizePlugin.files(.humanize, markdown: "---\nname: Glance Humanize\nkeep-coding-instructions: true\n---\n\nBody\n")
  #expect(Set(files.keys) == [".claude-plugin/plugin.json", "output-styles/humanize.md"])
  #expect(files["output-styles/humanize.md"] == "---\nforce-for-plugin: true\nname: Glance Humanize\nkeep-coding-instructions: true\n---\n\nBody\n")
  let manifest = try #require(files[".claude-plugin/plugin.json"])
  let json = try JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any]
  #expect(json?["name"] as? String == "glance-humanize")
}
