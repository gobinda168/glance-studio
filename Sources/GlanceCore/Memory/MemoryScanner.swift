import Foundation

/// Brings the memory up to date with its sources (spec 2026-12-25-agent-memory-design.md, "Collecting"): what's new in
/// Claude Code's and Codex's sessions, then Claude's memory files and Journal's entries as they are now. A source that
/// can't be read is left for the next scan. Blocks until done: callers run it off the main thread.
public enum MemoryScanner {
  public static func scan(into memory: AgentMemory, journal: URL,
                          home: URL = FileManager.default.homeDirectoryForCurrentUser,
                          temporary: String = NSTemporaryDirectory()) throws {
    var known: [String: String?] = [:]
    func project(_ folder: String) -> String? {
      if let project = known[folder] { return project }
      let project = MemoryProject.of(folder)
      known[folder] = .some(project)
      return project
    }
    let projects = home.appendingPathComponent(".claude/projects")
    // Claude first: whether a copy in Codex is needed depends on what is kept of the original.
    try claude(projects, into: memory, project: project, temporary: temporary)
    try codex(home.appendingPathComponent(".codex"), into: memory, project: project, temporary: temporary)
    if let notes = try? notes(projects, project: project) { try memory.mirror(notes, from: .note) }
    if let entries = try? entries(journal, project: project) { try memory.mirror(entries, from: .journal) }
  }

  private static func claude(_ projects: URL, into memory: AgentMemory, project: (String) -> String?,
                             temporary: String) throws {
    let marks = try memory.marks()
    for url in UsageScanner.transcripts(in: projects) where url.deletingLastPathComponent().lastPathComponent != "subagents" {
      guard var mark = UsageScanner.unread(url, since: marks[url.path]) else { continue }
      var items: [MemoryItem] = []
      guard let end = UsageScanner.readLines(url, from: mark.offset, line: { line, _ in
        if let item = MemoryImport.claude(line: line, project: project, temporary: temporary) { items.append(item) }
      }) else { continue }
      mark.offset = end
      try memory.add(items, path: url.path, mark: mark)
    }
  }

  private static func codex(_ folder: URL, into memory: AgentMemory, project: (String) -> String?,
                            temporary: String) throws {
    let marks = try memory.marks()
    let originals = (try? Data(contentsOf: folder.appendingPathComponent("external_agent_session_imports.json")))
      .map(MemoryImport.originals) ?? [:]
    let unpacked = URL(fileURLWithPath: temporary).appendingPathComponent("glance-memory-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: unpacked) }
    for url in codexFiles(in: folder) {
      guard var mark = UsageScanner.unread(url, since: marks[url.path]),
            let file = url.pathExtension == "zst" ? unpack(url, to: unpacked) : url else { continue }
      var items: [MemoryItem] = []
      if let session = firstLine(of: file).flatMap({ MemoryImport.codexSession(line: $0, temporary: temporary) }) {
        let copied = originals[session.id]
        let original = try copied.flatMap { try memory.hasClaudeSession($0.session) ? nil : $0 }
        let place = project(session.folder)
        guard let end = UsageScanner.readLines(file, from: mark.offset, line: { line, _ in
          if let item = MemoryImport.codex(line: line, session: session, isCopy: copied != nil, original: original,
                                           project: place) { items.append(item) }
        }) else { continue }
        mark.offset = end
      }
      try memory.add(items, path: url.path, mark: mark)
    }
  }

  /// Codex's session files, archived ones too. It compresses one it hasn't touched for some days.
  static func codexFiles(in folder: URL) -> [URL] {
    ["sessions", "archived_sessions"].flatMap { name in
      FileManager.default.enumerator(at: folder.appendingPathComponent(name), includingPropertiesForKeys: nil)?
        .compactMap { $0 as? URL } ?? []
    }.filter { $0.path.hasSuffix(".jsonl") || $0.path.hasSuffix(".jsonl.zst") }.sorted { $0.path < $1.path }
  }

  /// `url` decompressed to `file`; nil when that fails.
  /// shortcut: macOS can't read zstd, so this needs Homebrew's `zstd`; bundle a decoder when users without it miss
  /// their older Codex sessions.
  private static func unpack(_ url: URL, to file: URL) -> URL? {
    let tools = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd"]
    guard let tool = tools.first(where: FileManager.default.isExecutableFile),
          GitHubCLI.execute(tool, ["-d", "-q", "-f", "-o", file.path, "--", url.path], timeout: 60)?.status == 0
    else { return nil }
    return file
  }

  private static func firstLine(of url: URL) -> String? {
    guard let file = fopen(url.path, "r") else { return nil }
    defer { fclose(file) }
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer { free(line) }
    return getline(&line, &capacity, file) > 0 ? line.map { String(cString: $0) } : nil
  }

  /// Every project's memory files but `MEMORY.md`, the list of the others.
  private static func notes(_ projects: URL, project: (String) -> String?) throws -> [MemoryItem] {
    let files = FileManager.default
    return try files.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil).flatMap { folder -> [MemoryItem] in
      let memory = folder.appendingPathComponent("memory")
      guard files.fileExists(atPath: memory.path) else { return [] }
      let name = folder.lastPathComponent
      let place = MemoryProject.folder(named: name).map(project) ?? name
      return try files.contentsOfDirectory(at: memory, includingPropertiesForKeys: [.contentModificationDateKey])
        .filter { $0.pathExtension == "md" && $0.lastPathComponent != "MEMORY.md" }
        .map { file in
          MemoryImport.note(String(decoding: try Data(contentsOf: file), as: UTF8.self), file: file,
                            changed: try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast,
                            project: place)
        }
    }
  }

  /// Journal's entries, none when it was never on.
  private static func entries(_ journal: URL, project: (String) -> String?) throws -> [MemoryItem] {
    guard FileManager.default.fileExists(atPath: journal.path),
          let first = JournalDay(key: "0000-01-01"), let last = JournalDay(key: "9999-12-31") else { return [] }
    return try JournalStore(url: journal).entries(from: first, through: last).map {
      MemoryImport.journal($0, calendar: .current, project: $0.project.flatMap(project))
    }
  }
}
