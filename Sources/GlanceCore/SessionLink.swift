import Foundation

/// The Claude Code session a Studio terminal runs (spec 2026-10-11-humanize-summaries-design.md, "Session isolation"):
/// read from the file `mods/glance-session`'s SessionStart hook writes, `<surface uuid>.json` holding the hook's input.
/// Anything local can write there, so the name must be a UUID and the transcript must be a Claude Code one.
public struct SessionLink: Equatable, Sendable {
  public let surface: UUID
  public let sessionID: String
  public let transcriptPath: String
  public let cwd: String?
  /// startup, resume, clear or compact.
  public let source: String?

  public init(surface: UUID, sessionID: String, transcriptPath: String, cwd: String?, source: String?) {
    self.surface = surface
    self.sessionID = sessionID
    self.transcriptPath = transcriptPath
    self.cwd = cwd
    self.source = source
  }

  private struct Input: Codable {
    let hook_event_name: String
    let session_id: String?
    let transcript_path: String?
    let cwd: String?
    let source: String?
  }

  public static func parse(fileName: String, data: Data, home: String) -> SessionLink? {
    guard fileName.hasSuffix(".json"), let surface = UUID(uuidString: String(fileName.dropLast(5))),
      let input = try? JSONDecoder().decode(Input.self, from: data), input.hook_event_name == "SessionStart",
      let id = input.session_id, !id.isEmpty, let path = input.transcript_path,
      HookEvent(name: input.hook_event_name, sessionID: id, transcriptPath: path, cwd: input.cwd)
        .isTranscriptPathAllowed(home: home)
    else { return nil }
    return SessionLink(surface: surface, sessionID: id, transcriptPath: path, cwd: input.cwd, source: input.source)
  }

  // MARK: A session in the background

  private struct Job: Decodable {
    let linkScanPath: String?
    let cwd: String?
  }

  /// The session of a terminal that shows a background one (`claude attach <job>`, which is also what `claude --resume`
  /// becomes while that session still runs). Its SessionStart hook ran in the terminal it began in, if at all, so this
  /// one gets no link from it. Claude Code's file for the job names the transcript it is on now, also after a `/clear`.
  public static func attached(surface: UUID, executable: String?, arguments: [String], home: String,
                              read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> SessionLink? {
    guard ChatRoute.isClaude(executable: executable, arguments: arguments), arguments.count > 2, arguments[1] == "attach" else { return nil }
    let job = arguments[2].prefix(8)  // a job is named by the first 8 digits of its first session's id
    guard job.count == 8, job.allSatisfy({ $0.isASCII && $0.isHexDigit }),
      let data = read("\(home)/.claude/jobs/\(job)/state.json"), let state = try? JSONDecoder().decode(Job.self, from: data),
      let path = state.linkScanPath
    else { return nil }
    let id = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    guard !id.isEmpty, HookEvent(name: "SessionStart", sessionID: id, transcriptPath: path, cwd: state.cwd).isTranscriptPathAllowed(home: home)
    else { return nil }
    return SessionLink(surface: surface, sessionID: id, transcriptPath: path, cwd: state.cwd, source: "resume")
  }

  /// The link as the hook writes it.
  public func fileData() throws -> Data {
    try JSONEncoder().encode(Input(hook_event_name: "SessionStart", session_id: sessionID, transcript_path: transcriptPath, cwd: cwd, source: source))
  }
}
