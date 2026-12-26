import Foundation

/// What a running Claude says about itself in `<claude folder>/sessions/<pid>.json`. A question cancelled before Claude
/// said anything leaves no trace in the transcript, so this is the only place that tells the turn is over.
enum ClaudeSessionState {
  private struct File: Decodable {
    let sessionId: String?, status: String?, statusUpdatedAt: Double?
  }

  /// Since when the session of this transcript (`<claude folder>/projects/<project>/<session>.jsonl`) is idle; nil when
  /// it is at work, or nothing says.
  static func idleSince(transcript path: String) -> Date? {
    let transcript = URL(fileURLWithPath: path), session = transcript.deletingPathExtension().lastPathComponent
    let folder = transcript.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("sessions")
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let states = files.filter { $0.pathExtension == "json" }
      .compactMap { try? JSONDecoder().decode(File.self, from: Data(contentsOf: $0)) }
      .filter { $0.sessionId == session }
    // A Claude that crashed leaves its file behind, so the newest word counts.
    guard let last = states.max(by: { ($0.statusUpdatedAt ?? 0) < ($1.statusUpdatedAt ?? 0) }), last.status == "idle",
          let at = last.statusUpdatedAt else { return nil }
    return Date(timeIntervalSince1970: at / 1000)
  }
}

extension SessionTimeline {
  /// Ends the turn when Claude itself says it went idle after the last sign of work. True when that changed something.
  public mutating func stopIfIdle(transcript path: String) -> Bool {
    guard live.working, let workedAt, let idle = ClaudeSessionState.idleSince(transcript: path), idle > workedAt else { return false }
    stopped()
    return true
  }
}
