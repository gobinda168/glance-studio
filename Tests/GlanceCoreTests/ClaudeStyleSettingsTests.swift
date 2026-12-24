import Testing
@testable import GlanceCore

@Test func summaryModeFallsBackToManual() {
  #expect(SummaryMode(stored: nil) == .manual)
  #expect(SummaryMode(stored: "nonsense") == .manual)
  #expect(SummaryMode(stored: "always") == .always)
  #expect(SummaryMode.allCases.map(\.name) == ["Manual", "Once per session", "Always"])
}

@Test func shortIsWhatNobodyChoseGetsWithTheFeatureOn() {
  #expect(ResponseStyle.chosen(nil, shortOn: true) == .short && ResponseStyle.chosen("nonsense", shortOn: true) == .short)
  #expect(ResponseStyle.chosen(nil, shortOn: false) == .claudeDefault && ResponseStyle.chosen("short", shortOn: false) == .claudeDefault)
  #expect(ResponseStyle.chosen("claudeDefault", shortOn: true) == .claudeDefault && ResponseStyle.chosen("humanize", shortOn: true) == .humanize)
  #expect(ResponseStyle.choices(shortOn: true).map(\.name) == ["Claude Default", "Glance Humanize", "Short"])
  #expect(ResponseStyle.choices(shortOn: false) == [.claudeDefault, .humanize])
}
