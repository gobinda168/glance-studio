import Foundation

/// What Glance remembers, on disk (spec 2026-12-25-agent-memory-design.md): `memory.sqlite` in WAL mode, readable by the
/// user only, every call on the store's own serial queue. Several processes write it, the helper as it collects and each
/// `glance mcp` as it saves a fact, so a transaction takes the write lock first.
public final class AgentMemory: @unchecked Sendable {
  public static let schema = 1

  /// The file was written by a newer Glance: it's left alone, never moved aside.
  public struct NewerSchema: Error, CustomStringConvertible {
    public let found: Int
    public var description: String { "The memory was saved by a newer Glance (schema \(found)). Update Glance to use it." }
  }

  /// An item with the id the tools use for it.
  public struct Kept: Equatable, Sendable {
    public let id: Int
    public var item: MemoryItem
  }

  /// Glance's `memory.sqlite`; `GLANCE_MEMORY_FILE` is for tests.
  public static func file(environment: [String: String] = ProcessInfo.processInfo.environment,
                          home: String = NSHomeDirectory()) -> URL {
    if let path = environment["GLANCE_MEMORY_FILE"], !path.isEmpty { return URL(fileURLWithPath: path) }
    return URL(fileURLWithPath: home + "/Library/Application Support/Glance/memory.sqlite")
  }

  private let db: SQLiteDatabase
  private let queue = DispatchQueue(label: "dev.glance.memory")

  public init(url: URL) throws {
    let isNew = !FileManager.default.fileExists(atPath: url.path)
    db = try SQLiteDatabase(url: url, name: "memory")
    // Before the first write: SQLite gives the files it adds beside this one the same permissions.
    if isNew { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    try queue.sync { try migrate() }
  }

  /// The store at `url`, checked. A damaged file is renamed `memory-damaged-<seconds>.sqlite` beside it and a fresh
  /// store starts; `movedAside` says where it went.
  public static func open(url: URL, now: Date = Date()) throws -> (store: AgentMemory, movedAside: URL?) {
    try SQLiteDatabase.openOrReplace(url, unless: NewerSchema.self, now: now) { url in
      let store = try AgentMemory(url: url)
      try store.check()
      return store
    }
  }

  private func check() throws {
    try queue.sync {
      var check = ""
      try db.query("PRAGMA quick_check", []) { if check.isEmpty { check = $0.text(0) ?? "" } }
      guard check == "ok" else { throw SQLiteFailure(description: "The memory failed its check: \(check)") }
    }
  }

  private func migrate() throws {
    try db.exec("PRAGMA journal_mode = WAL")
    try db.exec("CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)")
    if let found = try meta("schema").flatMap(Int.init) {
      if found > Self.schema { throw NewerSchema(found: found) }
      return
    }
    try db.transaction(immediate: true) {
      try db.exec("""
        CREATE TABLE IF NOT EXISTS items (
          id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT NOT NULL, external_id TEXT NOT NULL, role TEXT,
          agent TEXT NOT NULL, project TEXT, session TEXT, time REAL NOT NULL, title TEXT NOT NULL, text TEXT NOT NULL,
          replaced INTEGER NOT NULL DEFAULT 0, UNIQUE(source, external_id));
        CREATE INDEX IF NOT EXISTS items_session ON items(session, time);
        CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(
          title, text, content='items', content_rowid='id', tokenize='porter unicode61');
        CREATE TRIGGER IF NOT EXISTS items_added AFTER INSERT ON items BEGIN
          INSERT INTO words(rowid, title, text) VALUES (new.id, new.title, new.text);
        END;
        CREATE TRIGGER IF NOT EXISTS items_removed AFTER DELETE ON items BEGIN
          INSERT INTO words(words, rowid, title, text) VALUES ('delete', old.id, old.title, old.text);
        END;
        CREATE TRIGGER IF NOT EXISTS items_changed AFTER UPDATE OF title, text ON items BEGIN
          INSERT INTO words(words, rowid, title, text) VALUES ('delete', old.id, old.title, old.text);
          INSERT INTO words(rowid, title, text) VALUES (new.id, new.title, new.text);
        END;
        CREATE TABLE IF NOT EXISTS files (
          path TEXT PRIMARY KEY, offset INTEGER NOT NULL, inode INTEGER NOT NULL, size INTEGER NOT NULL);
        """)
      try db.run("INSERT OR IGNORE INTO meta(key, value) VALUES ('schema', ?)", [.text("\(Self.schema)")])
    }
  }

  private func meta(_ key: String) throws -> String? {
    var value: String?
    try db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]) { value = $0.text(0) }
    return value
  }

  // MARK: On or off

  /// Whether the user turned Memory on: the agents' tools follow it.
  public func isOn() throws -> Bool { try queue.sync { try meta("on") == "1" } }

  public func setOn(_ on: Bool) throws {
    try queue.sync {
      try db.run("INSERT OR REPLACE INTO meta(key, value) VALUES ('on', ?)", [.text(on ? "1" : "0")])
    }
  }

  // MARK: Collecting

  /// A session file's new messages (one already kept stays as it was) and how far the file was read.
  public func add(_ items: [MemoryItem], path: String, mark: UsageStore.FileMark) throws {
    try queue.sync {
      try db.transaction(immediate: true) {
        for item in items { try insert(item, onConflict: "DO NOTHING") }
        try db.run("INSERT OR REPLACE INTO files(path, offset, inode, size) VALUES (?, ?, ?, ?)",
                   [.text(path), .int(mark.offset), .int(mark.inode), .int(mark.size)])
      }
    }
  }

  /// Makes what is kept from `source` exactly `items`: new ones added, changed ones updated, the others removed.
  public func mirror(_ items: [MemoryItem], from source: MemoryItem.Source) throws {
    try queue.sync {
      try db.transaction(immediate: true) {
        var gone: [String: Int] = [:]
        try db.query("SELECT external_id, id FROM items WHERE source = ?", [.text(source.rawValue)]) { row in
          gone[row.text(0) ?? ""] = row.int(1)
        }
        for item in items {
          gone[item.externalID] = nil
          try insert(item, onConflict: """
            DO UPDATE SET project = excluded.project, time = excluded.time, title = excluded.title, text = excluded.text
            WHERE project IS NOT excluded.project OR time <> excluded.time OR title <> excluded.title
              OR text <> excluded.text
            """)
        }
        for id in gone.values { try db.run("DELETE FROM items WHERE id = ?", [.int(id)]) }
      }
    }
  }

  private func insert(_ item: MemoryItem, onConflict: String) throws {
    try db.run("""
      INSERT INTO items(source, external_id, role, agent, project, session, time, title, text)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(source, external_id) \(onConflict)
      """, [.text(item.source.rawValue), .text(item.externalID), .text(item.role?.rawValue), .text(item.agent),
            .text(item.project), .text(item.session), .real(item.time.timeIntervalSince1970), .text(item.title),
            .text(item.text)])
  }

  /// How far each session file was read.
  public func marks() throws -> [String: UsageStore.FileMark] {
    try queue.sync {
      var marks: [String: UsageStore.FileMark] = [:]
      try db.query("SELECT path, offset, inode, size FROM files", []) { row in
        marks[row.text(0) ?? ""] = UsageStore.FileMark(offset: row.int(1) ?? 0, inode: row.int(2) ?? 0,
                                                       size: row.int(3) ?? 0)
      }
      return marks
    }
  }

  /// Whether messages of the Claude session `id` are kept.
  public func hasClaudeSession(_ id: String) throws -> Bool {
    try queue.sync {
      var found = false
      try db.query("SELECT 1 FROM items WHERE session = ? AND source = 'claude' LIMIT 1", [.text(id)]) { _ in found = true }
      return found
    }
  }

  // MARK: Looking things up

  private static let columns = "i.id, i.source, i.external_id, i.role, i.agent, i.project, i.session, i.time, i.title"

  /// Runs `SELECT <columns>, <text> …`.
  private func kept(_ text: String, _ rest: String, _ values: [SQLiteDatabase.Value]) throws -> [Kept] {
    var found: [Kept] = []
    try db.query("SELECT \(Self.columns), \(text) \(rest)", values) { row in
      guard let id = row.int(0), let source = row.text(1).flatMap(MemoryItem.Source.init(rawValue:)) else { return }
      found.append(Kept(id: id, item: MemoryItem(
        source: source, externalID: row.text(2) ?? "", role: row.text(3).flatMap(MemoryItem.Role.init(rawValue:)),
        agent: row.text(4) ?? "", project: row.text(5), session: row.text(6),
        time: Date(timeIntervalSince1970: row.double(7)), title: row.text(8) ?? "", text: row.text(9) ?? "")))
    }
    return found
  }

  /// The best `limit` matches for any of `query`'s words, each item's `text` cut down to the words around the match.
  /// Saved facts, memory files and Journal entries come first and take at most half the places while there are messages
  /// to fill the rest: on real data, ranking the two together buried one kind or the other. `projects` nil is all of
  /// them.
  public func search(_ query: String, in projects: [String]? = nil, limit: Int) throws -> [Kept] {
    // Quoted, so nothing in it reads as search syntax.
    let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(32).map { "\"\($0)\"" }
    guard !words.isEmpty else { return [] }
    func matches(_ notes: Bool) throws -> [Kept] {
      let inProjects = projects.map { " AND i.project IN (\($0.map { _ in "?" }.joined(separator: ", ")))" } ?? ""
      return try kept("snippet(words, 1, '', '', '…', 48)", """
        FROM words JOIN items i ON i.id = words.rowid
        WHERE words MATCH ? AND i.replaced = 0 AND i.source \(notes ? "" : "NOT") IN ('saved', 'note', 'journal')\(inProjects)
        ORDER BY bm25(words, 2.0, 1.0) LIMIT ?
        """, [.text(words.joined(separator: " OR "))] + (projects ?? []).map { .text($0) } + [.int(limit)])
    }
    return try queue.sync {
      let notes = try matches(true), messages = try matches(false)
      let first = notes.prefix(max(limit - limit / 2, limit - messages.count))
      return Array(first + messages.prefix(limit - first.count))
    }
  }

  /// The item with `id`; nil when there is none, or when a newer fact replaced it.
  public func item(_ id: Int) throws -> Kept? {
    try queue.sync { try kept("i.text", "FROM items i WHERE i.id = ? AND i.replaced = 0", [.int(id)]).first }
  }

  /// The `count` messages just before and just after a session's message, oldest first.
  public func around(_ message: Kept, count: Int) throws -> (before: [Kept], after: [Kept]) {
    guard let session = message.item.session else { return ([], []) }
    func side(_ comparison: String, _ order: String) throws -> [Kept] {
      try kept("i.text", """
        FROM items i WHERE i.session = ? AND i.source = ? AND (i.time, i.id) \(comparison) (?, ?)
        ORDER BY i.time \(order), i.id \(order) LIMIT ?
        """, [.text(session), .text(message.item.source.rawValue), .real(message.item.time.timeIntervalSince1970),
              .int(message.id), .int(count)])
    }
    return try queue.sync { (try side("<", "DESC").reversed(), try side(">", "ASC")) }
  }

  /// Every project something is kept from.
  public func projects() throws -> [String] {
    try queue.sync {
      var projects: [String] = []
      try db.query("SELECT DISTINCT project FROM items WHERE project IS NOT NULL ORDER BY project", []) { row in
        if let project = row.text(0) { projects.append(project) }
      }
      return projects
    }
  }

  // MARK: Saved facts

  /// Keeps `text` and returns its id; the same words again for the same project keep the id they have. `old` is a saved
  /// fact this one replaces: it stays in the file and leaves the search.
  public func remember(_ text: String, agent: String, project: String?, replacing old: Int? = nil,
                       now: Date = Date()) throws -> Int {
    try queue.sync {
      try db.transaction(immediate: true) {
        func known() throws -> Int? {
          var id: Int?
          try db.query("""
            SELECT id FROM items WHERE source = 'saved' AND replaced = 0 AND text = ? AND project IS ?
            """, [.text(text), .text(project)]) { id = $0.int(0) }
          return id
        }
        if try known() == nil {
          try insert(MemoryItem(source: .saved, externalID: UUID().uuidString, agent: agent, project: project, time: now,
                                text: text), onConflict: "DO NOTHING")
        }
        guard let id = try known() else { throw SQLiteFailure(description: "The fact couldn't be saved.") }
        if let old, old != id {
          try db.run("UPDATE items SET replaced = 1 WHERE id = ? AND source = 'saved'", [.int(old)])
        }
        return id
      }
    }
  }
}
