import Foundation
import Testing
@testable import GlanceCore

private let surface = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

@Test func everySurfaceGetsItsIdAndTheLinksFolder() {
  let env = SurfaceClaudeEnvironment.make(surface: surface, linksFolder: "/c/links", inheritedPluginDirs: "/c/mods/glance-replies", styleDir: nil)
  #expect(env == ["GLANCE_SURFACE_ID": surface.uuidString, "GLANCE_SESSION_LINKS": "/c/links"])
}

@Test func aStyleAddsItsPluginAfterTheInheritedOnes() {
  let env = SurfaceClaudeEnvironment.make(surface: surface, linksFolder: "/c/links", inheritedPluginDirs: "/c/mods/glance-replies", styleDir: "/c/h")
  #expect(env["CLAUDE_CODE_PLUGIN_DIRS"] == "/c/mods/glance-replies:/c/h")
}
