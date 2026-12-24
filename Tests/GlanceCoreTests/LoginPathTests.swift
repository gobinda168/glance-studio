import Testing
@testable import GlanceCore

@Test func readsThePathBetweenMarkersDespiteShellNoise() {
  let m = LoginPath.marker
  #expect(LoginPath.parse("Last login: today\n\(m)/opt/homebrew/bin:/usr/bin\(m)\n") == "/opt/homebrew/bin:/usr/bin")
  #expect(LoginPath.parse("no markers here") == nil)
  #expect(LoginPath.parse("\(m)\(m)") == nil)
}
