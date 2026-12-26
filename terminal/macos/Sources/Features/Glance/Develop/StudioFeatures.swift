import Foundation
import GlanceCore
import GlanceKit

/// The features this build has (GlanceCore's `Feature`): the GA ones, and in a development build the rest too, unless
/// they're switched off in the Develop menu, which remembers the choice (`featureChoices` in Glance's defaults). A
/// release build ignores the choices.
@MainActor
final class StudioFeatures: ObservableObject {
    static let shared = StudioFeatures()

    private static let defaults = UserDefaults(suiteName: "dev.glance.Glance") ?? .standard
    private static let choicesKey = "featureChoices"

    /// A development build: the Develop menu shows, and its choices count.
    let isDevelopment: Bool
    @Published private(set) var enabled: Set<Feature>

    private init() {
        let development = AppVersion.current.isDevelopment
        isDevelopment = development
        enabled = Feature.enabled(development: development, choices: Self.savedChoices())
        Prefs.summariesOn = enabled.contains(.summaries)
        Prefs.shortRepliesOn = enabled.contains(.commandCenter)
    }

    func isOn(_ feature: Feature) -> Bool { enabled.contains(feature) }

    /// The Command board holds tasks: `Feature.tasks`, which is nothing without Command Center.
    var tasksOn: Bool { Self.tasksOn(in: enabled) }
    static func tasksOn(in enabled: Set<Feature>) -> Bool { enabled.contains(.tasks) && enabled.contains(.commandCenter) }

    /// The Needs you panel (and the pet): on the tasks board's lanes and Needs You's prompts.
    var petOn: Bool { tasksOn && enabled.contains(.pet) && enabled.contains(.needsYou) }

    /// The Develop menu's switch, saved and applied at once: a side bar whose feature goes off gives way to Terminal's,
    /// the Browser switched on starts its Slack workspaces and Atlassian sites (switched off, they run until Studio quits), Journal and Usage
    /// switched on or off start or stop their timers, and Notifications switched on starts its sources (switched off,
    /// they stop posting), Automations switched on starts its engine (switched off, it stops its triggers and runs),
    /// and the orb channel listens or stops.
    func set(_ feature: Feature, on: Bool) {
        var saved = Self.defaults.dictionary(forKey: Self.choicesKey) ?? [:]
        saved[feature.rawValue] = on
        Self.defaults.set(saved, forKey: Self.choicesKey)
        enabled = Feature.enabled(development: isDevelopment, choices: Self.savedChoices())
        Prefs.summariesOn = isOn(.summaries)
        Prefs.shortRepliesOn = isOn(.commandCenter)
        SidebarModeModel.shared.featuresChanged()
        if feature == .worktrees || feature == .commandCenter { WorktreeTracking.sync() }
        if feature == .browser && isOn(.browser) { BrowserApps.shared.start() }
        if feature == .journal { isOn(.journal) ? JournalService.shared.start() : JournalService.shared.stop() }
        if feature == .usage { isOn(.usage) ? UsageService.shared.start() : UsageService.shared.stop() }
        if feature == .memory { MemoryService.shared.sync(feature: isOn(.memory)) }
        if feature == .tickets { isOn(.tickets) ? GlanceTerminalHost.shared.startTickets() : TicketService.shared.stop() }
        if feature == .automations {
            isOn(.automations) ? GlanceTerminalHost.shared.startAutomations() : GlanceTerminalHost.shared.stopAutomations()
        }
        if feature == .meetingNotes {
            MeetingNudger.shared.offersRecording = isOn(.meetingNotes)
            isOn(.meetingNotes) && Prefs.meetingOfferCalls ? CallNudger.shared.start() : CallNudger.shared.stop()
        }
        if feature == .notifications {
            if isOn(.notifications) { GlanceTerminalHost.shared.startNotifications() }
            else { MeetingNudger.shared.postsNotices = false }
        }
        if feature == .orbChannel {
            isOn(.orbChannel) ? OrbChannelStudio.start() : OrbChannelStudio.stop()
            GlanceTerminalHost.shared.refreshFnMonitor()
        }
        if feature == .commandCenter && !isOn(.commandCenter) { GlanceMode.commandCenterSwitchedOff() }
        if feature == .browserColumn && !isOn(.browserColumn) { BrowserColumn.featureSwitchedOff() }
        // Command Center's session windows: on starts listening and tells the wrappers; off only stops telling them,
        // because dropping a connection would close windows a session is using.
        if feature == .commandCenter { AgentBrowserSessions.shared.start() }
        if feature == .tasks || feature == .commandCenter { TaskSessions.shared.sync() }
        if [.pet, .tasks, .commandCenter, .needsYou].contains(feature) { NeedsYouPanel.shared.sync() }
        if feature == .needsYou { isOn(.needsYou) ? NeedsYouStudio.shared.start() : NeedsYouStudio.shared.stop() }
        if [.pet, .petCore, .tasks, .commandCenter, .needsYou].contains(feature) { PetOrb.shared.sync() }
    }

    private static func savedChoices() -> [Feature: Bool] {
        Feature.choices(saved: defaults.dictionary(forKey: choicesKey) ?? [:])
    }
}
