import Foundation
import GlanceCore

/// Memory's switch (spec 2026-12-25-agent-memory-design.md, "Trust"). It is written into `memory.sqlite`, where every
/// `glance mcp` reads it, so off counts at once, with or without the helper; the helper collects while it is on.
@MainActor
public final class MemoryService {
  public static let shared = MemoryService()

  private let queue = DispatchQueue(label: "dev.glance.memory.service", qos: .userInitiated)
  private var collecting = false
  private var subscribed = false

  private init() {}

  /// Brings Memory in line with the user's switch, at launch and when it or the feature changes.
  public func sync(feature: Bool) {
    let on = feature && Prefs.memoryOn
    queue.async {
      let isOn = Self.write(on: on)
      DispatchQueue.main.async { MainActor.assumeIsolated { MemoryService.shared.collect(isOn) } }
    }
  }

  /// Writes the switch into the memory at `file` and returns whether it is on now. Makes no file for a memory that was
  /// never on.
  nonisolated static func write(on: Bool, file: URL = AgentMemory.file()) -> Bool {
    guard on || FileManager.default.fileExists(atPath: file.path) else { return false }
    do {
      let opened = try AgentMemory.open(url: file)
      if let aside = opened.movedAside { NSLog("Glance: the memory was damaged and is now \(aside.path)") }
      try opened.store.setOn(on)
      return on
    } catch {
      NSLog("Glance: the memory can't be used: \(error)")
      return false
    }
  }

  private func collect(_ on: Bool) {
    collecting = on
    if on {
      if !subscribed {
        subscribed = true
        // The helper is up again: it runs only what it's told to.
        HelperHost.shared.onEvent { event in
          if event == .ready, MemoryService.shared.collecting { HelperHost.shared.send(.memoryStart) }
        }
      }
      HelperHost.shared.start()
    }
    HelperHost.shared.send(on ? .memoryStart : .memoryStop)
  }
}
