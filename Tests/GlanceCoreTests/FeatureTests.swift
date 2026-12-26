import Testing
@testable import GlanceCore

private let released: Set<Feature> = [.browser, .agents, .automations, .tools, .journal, .cloud, .notifications, .usage, .meetingNotes, .tickets,
        .orbChannel, .needsYou, .secrets, .tabGroups, .summaries, .worktrees, .commandCenter, .explainerMode, .browserColumn, .tasks, .pet]

@Test func everyFeatureButMemoryAndThePetCoreIsGA() {
  #expect(Set(Feature.allCases) == released.union([.memory, .petCore]))
  #expect(Feature.unreleased == [.memory, .petCore])
}

@Test func aReleaseBuildHasTheGAFeaturesWhateverTheMenuSays() {
  #expect(Feature.enabled(development: false, choices: [:]) == released)
  #expect(Feature.enabled(development: false, choices: [.browser: false, .tools: false, .memory: true]) == released)
}

@Test func aDevelopmentBuildHasTheRestTooUnlessItIsSwitchedOff() {
  #expect(Feature.enabled(development: true, choices: [:]) == released.union([.memory, .petCore]))
  #expect(Feature.enabled(development: true, choices: [.browser: false, .journal: false]) == released.union([.memory, .petCore]))
  #expect(Feature.enabled(development: true, choices: [.agents: false, .memory: false, .petCore: false]) == released)
}

@Test func aGAFeatureIsOnInEveryBuildWhateverTheMenuSays() {
  #expect(Feature.isOn(isGA: true, development: false, choice: nil))
  #expect(Feature.isOn(isGA: true, development: true, choice: false))
  #expect(!Feature.isOn(isGA: false, development: false, choice: true))
  #expect(Feature.isOn(isGA: false, development: true, choice: nil))
  #expect(!Feature.isOn(isGA: false, development: true, choice: false))
}

@Test func everyFeatureHasATitle() {
  #expect(Feature.allCases.map(\.title)
    == ["Browser", "Agents", "Automations", "Tools", "Journal", "Glance Cloud", "Notifications", "Usage",
        "Meeting Notes", "Tickets", "Orb Channel", "Claude Needs You", "Secrets", "Tab Groups", "Summaries", "Worktrees", "Command Center", "Explainer Mode", "Browser Column", "Tasks Board", "Needs You Panel and Pet Orb", "Memory", "Upgraded Pet Core"])
}

@Test func aSwitchSavedForChatsOrJiraAndConfluenceCountsForTheBrowser() {
  #expect(Feature.choices(saved: ["chats": false]) == [.browser: false])
  #expect(Feature.choices(saved: ["atlassian": false]) == [.browser: false])
  #expect(Feature.choices(saved: ["chats": true, "atlassian": false]) == [.browser: true])
  #expect(Feature.choices(saved: ["browser": true, "chats": false]) == [.browser: true])
  #expect(Feature.choices(saved: ["tools": false, "nonsense": true, "journal": "yes"]) == [.tools: false])
}
