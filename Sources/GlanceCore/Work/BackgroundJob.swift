import Foundation

/// A command or agent Claude left running when it answered. Claude Code tells Claude when it ends, and Claude goes on.
public struct BackgroundJob: Equatable, Sendable, Identifiable {
  public let id: String
  public let name: String
  public let since: Date?

  /// Nothing waits for a server: it runs until it is stopped.
  /// shortcut: told by Claude's own words for the command; look at the ports it opens if servers still show up.
  public static func isServer(_ name: String) -> Bool {
    name.firstMatch(of: /^(serve|start|restart)\b|\b(dev server|server on|tunnel|emulator)\b/.ignoresCase()) != nil
  }

  /// The jobs a `<task-notification>` message says are over. One without a status only reports on a job that goes on.
  static func ended(in text: String) -> [String] {
    text.components(separatedBy: "</task-notification>").compactMap {
      $0.contains("<status>") ? SessionTimeline.between($0, "<task-id>", "</task-id>") : nil
    }
  }
}
