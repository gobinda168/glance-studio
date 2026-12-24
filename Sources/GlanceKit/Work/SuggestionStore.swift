import Combine
import Foundation
import GlanceCore

/// Claude's suggested tasks (`Captures/suggestions.json`): found in the transcripts the board has, kept until they are started
/// or dismissed. A transcript is only read on from where it was, so a long one costs its new lines.
@MainActor
public final class SuggestionStore: ObservableObject {
  public static let shared = SuggestionStore(folder: CaptureStore.folderURL)

  private struct Saved: Codable {
    var list = TaskSuggestionList()
    /// How far each transcript was read, by path.
    var offsets: [String: UInt64] = [:]
  }

  /// A session's transcript, and the main checkout of its project.
  public struct Source: Sendable {
    let session: String, transcript: String, project: String?
    public init(session: String, transcript: String, project: String?) { self.session = session; self.transcript = transcript; self.project = project }
  }

  @Published public private(set) var list: TaskSuggestionList
  private var offsets: [String: UInt64]
  private let url: URL
  /// False when the file is there and can't be read: it is never written over.
  private let isReadable: Bool
  private var reading: Task<Void, Never>?

  public init(folder: URL) {
    url = folder.appendingPathComponent("suggestions.json")
    let exists = FileManager.default.fileExists(atPath: url.path)
    let saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    isReadable = saved != nil || !exists
    if !isReadable { NSLog("Glance: suggestions.json can't be read; it is left as it is") }
    list = saved?.list ?? TaskSuggestionList()
    offsets = saved?.offsets ?? [:]
  }

  /// One read at a time, in the order asked for.
  public func read(_ sources: [Source]) async {
    let before = reading
    let mine = Task {
      await before?.value
      let from = offsets
      let results = await Task.detached(priority: .utility) {
        sources.compactMap { source in Self.scan(source, from: from[source.transcript] ?? 0).map { (source.transcript, $0) } }
      }.value
      guard !results.isEmpty else { return }
      var next = list
      for (path, result) in results {
        next.add(result.scan.found)
        result.scan.withdrawn.forEach { next.remove($0) }
        offsets[path] = result.end
      }
      let changed = next != list
      if changed { list = next }
      // A few lines without one aren't worth a write; read again after a restart, they find nothing again.
      if changed || results.contains(where: { path, result in result.end > (from[path] ?? 0) + 1 << 20 }) { save() }
    }
    reading = mine
    await mine.value
  }

  public func settle(_ resolved: [String: String]) { change { $0.settle(resolved) } }
  public func remove(_ id: String) { change { $0.remove(id) } }
  public func restore(_ one: TaskSuggestion) { change { $0.restore(one) } }

  private func change(_ edit: (inout TaskSuggestionList) -> Void) {
    var next = list
    edit(&next)
    guard next != list else { return }
    list = next
    save()
  }

  private func save() {
    guard isReadable else { return }
    do {
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      // Transcripts Claude Code has deleted needn't be remembered.
      let kept = offsets.filter { FileManager.default.fileExists(atPath: $0.key) }
      try JSONEncoder().encode(Saved(list: list, offsets: kept)).write(to: url, options: .atomic)
    } catch {
      NSLog("Glance: couldn't save suggestions.json: %@", error.localizedDescription)
    }
  }

  /// The whole lines after `start`. Nil when there is nothing new.
  private nonisolated static func scan(_ source: Source, from start: UInt64) -> (scan: SuggestionScan, end: UInt64)? {
    guard let file = FileHandle(forReadingAtPath: source.transcript) else { return nil }
    defer { try? file.close() }
    guard let size = try? file.seekToEnd() else { return nil }
    // Shorter than it was: written anew.
    var at = start <= size ? start : 0
    guard at < size, (try? file.seek(toOffset: at)) != nil else { return nil }
    var scan = SuggestionScan(session: source.session, project: source.project), rest = Data(), end = at
    while let chunk = try? file.read(upToCount: 1 << 20), !chunk.isEmpty {
      rest.append(chunk)
      while let newline = rest.firstIndex(of: 0x0A) {
        let line = rest[rest.startIndex..<newline]
        // Reading on begins before a call that has no result yet.
        let before = scan.isWaiting
        let begin = at
        at += UInt64(line.count + 1)
        scan.ingest(line)
        if !scan.isWaiting { end = at } else if !before { end = begin }
        rest = rest[(newline + 1)...]
      }
      rest = Data(rest)
    }
    return end == start && scan.found.isEmpty ? nil : (scan, end)
  }
}
