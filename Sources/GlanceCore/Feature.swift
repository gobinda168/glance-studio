import Foundation

/// A part of Glance Studio that ships once it's GA (2026-10-09). Until then a release build (scripts/release.sh) leaves
/// it out, and a development build has it unless it's switched off in the Develop menu.
public enum Feature: String, CaseIterable, Sendable {
  /// Browser: saved apps (Slack, Jira, Confluence, any site) and tabs, later dev servers, meetings and Claude (spec
  /// 2026-10-10-browser-design.md). It replaced Chats and Jira & Confluence.
  case browser
  /// Agents: automations whose steps are Claude with tools and that stop to ask you (spec
  /// 2026-10-10-agents-design.md). Needs Automations.
  case agents
  case automations
  case tools
  case journal
  case cloud
  /// Notifications: one inbox for Slack, GitHub, meetings and Claude (spec 2026-10-09-notifications-design.md).
  case notifications
  /// Usage: Claude Code tokens and their API-rate cost (spec 2026-10-09-token-usage-design.md).
  case usage
  /// Meeting notes: record a call, transcribe it on this Mac, notes by Claude (spec 2026-10-09-meeting-notes-design.md).
  case meetingNotes
  /// Tickets: the user's tickets ranked daily, statuses kept honest (spec 2026-10-09-tickets-design.md).
  case tickets
  /// Orb channel: Claude sessions reach the user through the orb, cards and voice (spec 2026-10-09-orb-channel-design.md).
  case orbChannel
  /// Claude needs you: the orb glows and a card answers a Studio split's permission, question or plan prompt (spec 2026-10-11-needs-input-orb-design.md).
  case needsYou
  /// Secrets: tokens Claude can use but never see (spec 2026-10-10-secrets-broker-design.md).
  case secrets
  /// Tab groups: named, foldable groups of terminal tabs in the Terminal side bar (spec
  /// 2026-10-11-tab-groups-design.md).
  case tabGroups
  /// Summaries: per-session transcript summaries and the Glance Humanize style (spec
  /// 2026-10-11-humanize-summaries-design.md).
  case summaries
  /// Worktrees: every worktree with its Claude sessions and who made each uncommitted change (spec
  /// 2026-10-22-multi-session-worktrees-design.md).
  case worktrees
  /// The Glance view of Claude sessions, proof of work and the session board (spec 2026-11-01-command-center-design.md).
  case commandCenter
  /// Explainer mode: a reply as a live page with Kokoro's voice, by hand or for every reply (spec
  /// 2026-11-03-explainer-mode-design.md). Needs Command Center.
  case explainerMode
  /// Browser column: a browser beside a terminal tab's terminal or Hyperviz view, signed in through the Browser's
  /// store (spec 2026-11-24-browser-column-design.md).
  case browserColumn
  /// Tasks: the Command board holds to-dos with their Claude sessions, not only sessions (spec
  /// 2026-12-23-tasks-board-design.md). Needs Command Center.
  case tasks
  /// The Needs you panel, and the pet orb that opens it (the same spec, §3 and §4). Needs Tasks and Claude Needs You.
  case pet
  /// Memory: what the user and their agents wrote in past sessions, for every agent to search (spec
  /// 2026-12-25-agent-memory-design.md).
  case memory
  /// Upgraded pet core: a small model on this Mac for the pet's small talk, and a quick Claude for its questions
  /// (`PetCore`). An experiment: needs Homebrew's llama.cpp.
  case petCore

  /// Generally available: in every build, and off the Develop menu. All but Memory and the pet core are since
  /// 0.1.0-beta.19 (2026-12-24); a new unpolished feature starts at `false`.
  public var isGA: Bool {
    switch self {
    case .browser, .agents, .automations, .tools, .journal, .cloud, .notifications, .usage, .meetingNotes, .tickets,
         .orbChannel, .needsYou, .secrets, .tabGroups, .summaries, .worktrees, .commandCenter, .explainerMode,
         .browserColumn, .tasks, .pet: true
    case .memory, .petCore: false
    }
  }

  /// Its name in the Develop menu.
  public var title: String {
    switch self {
    case .browser: "Browser"
    case .agents: "Agents"
    case .automations: "Automations"
    case .tools: "Tools"
    case .journal: "Journal"
    case .cloud: "Glance Cloud"
    case .notifications: "Notifications"
    case .usage: "Usage"
    case .meetingNotes: "Meeting Notes"
    case .tickets: "Tickets"
    case .orbChannel: "Orb Channel"
    case .needsYou: "Claude Needs You"
    case .secrets: "Secrets"
    case .tabGroups: "Tab Groups"
    case .summaries: "Summaries"
    case .worktrees: "Worktrees"
    case .commandCenter: "Command Center"
    case .explainerMode: "Explainer Mode"
    case .browserColumn: "Browser Column"
    case .tasks: "Tasks Board"
    case .pet: "Needs You Panel and Pet Orb"
    case .memory: "Memory"
    case .petCore: "Upgraded Pet Core"
    }
  }

  /// What the Develop menu switches: the features not GA yet.
  public static var unreleased: [Feature] { allCases.filter { !$0.isGA } }

  /// The Develop menu's saved switches (`featureChoices`: raw value → Bool). A switch saved for Chats or Jira &
  /// Confluence, before both became the Browser (2026-10-10), counts for the Browser unless it has its own; Chats first.
  public static func choices(saved: [String: Any]) -> [Feature: Bool] {
    var choices: [Feature: Bool] = [:]
    for (key, value) in saved {
      if let feature = Feature(rawValue: key), let on = value as? Bool { choices[feature] = on }
    }
    if choices[.browser] == nil, let on = (saved["chats"] as? Bool) ?? (saved["atlassian"] as? Bool) {
      choices[.browser] = on
    }
    return choices
  }

  /// The features this build has. `choices` are the Develop menu's switches (false is off); only a development build
  /// follows them.
  public static func enabled(development: Bool, choices: [Feature: Bool]) -> Set<Feature> {
    Set(allCases.filter { isOn(isGA: $0.isGA, development: development, choice: choices[$0]) })
  }

  /// A GA feature is on in every build; any other only in a development build, and there unless it was switched off.
  static func isOn(isGA: Bool, development: Bool, choice: Bool?) -> Bool {
    isGA || (development && choice != false)
  }
}
