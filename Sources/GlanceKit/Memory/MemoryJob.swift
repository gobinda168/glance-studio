import Foundation
import GlanceCore

/// Memory's collecting (spec 2026-12-25-agent-memory-design.md), run by the helper process (`glance helper`): what the
/// user and their agents wrote since the last time goes into `memory.sqlite` when started, then every 2 minutes.
public final class MemoryJob: @unchecked Sendable {
  private let queue = DispatchQueue(label: "dev.glance.memory.job", qos: .utility)
  private var timer: DispatchSourceTimer?

  public init() {}

  public func start() {
    queue.async { [self] in
      guard timer == nil else { return }
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(deadline: .now(), repeating: UsageJob.interval, leeway: .seconds(10))
      timer.setEventHandler { Self.scan() }
      timer.resume()
      self.timer = timer
    }
  }

  /// A scan under way finishes.
  public func stop() {
    queue.async { [self] in
      timer?.cancel()
      timer = nil
    }
  }

  /// What fails is read again by the next scan.
  private static func scan() {
    guard let memory = try? AgentMemory(url: AgentMemory.file()) else { return }
    try? MemoryScanner.scan(into: memory, journal: JournalService.folder.appendingPathComponent("journal.sqlite"))
  }
}
