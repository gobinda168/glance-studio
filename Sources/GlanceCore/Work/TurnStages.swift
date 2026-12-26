import Foundation
import os

/// How far a turn's code is, and what Claude does right now, read from the turn's own tool calls (spec
/// 2026-12-25-hyperviz-live-page-design.md §2). A mark turns only while Claude does that very thing.
public enum TurnStages {
  public enum Stage: String, CaseIterable, Sendable { case code = "Code", test = "Test", pr = "PR", merge = "Merge" }

  // MARK: What a tool call is

  /// Known test runners at the start of a simple command, behind what they are often started with.
  static let testCommand = #"^(?:(?:timeout\s+\S+|npx|bunx|pnpm(?: exec| dlx)?|yarn|bun x|uv run|poetry run|bundle exec|python3? -m|nice|caffeinate(?: -\w+)*)\s+)*(?:(?:npm|pnpm|yarn|bun|deno)\s+(?:run\s+)?(?:t|tests?(?:[:\-]\S+)?|e2e)(?=\s|$)|tests?(?::\S+)?(?=\s|$)|swift\s+test|cargo\s+(?:nextest|test)|go\s+test|pytest|unittest|jest|vitest|mocha|playwright\s+test|cypress\s+run|rspec|mix\s+test|(?:\./)?gradlew?\s.*[tT]est\S*|mvn\s.*(?:test|verify)|make\s+(?:\S+\s+)*(?:test|check)|xcodebuild\s.*\btest|ctest|phpunit|dotnet\s+test|flutter\s+test|claude\s+plugin\s+test|\S*(?:build|run|dev|ci|check)\S*\.(?:sh|py|mjs|js)\s+tests?|(?:(?:ba|z)?sh|node|python3?)?\s*\S*\btests?\.(?:sh|py|mjs|js))(?=\s|$)"#
  private static func setup(_ match: String) -> ProofSetup { ProofSetup(checks: [ProofSetup.Check(name: "", match: match)]) }
  private static let commands: [(stage: Stage, setup: ProofSetup)] = [
    (.test, setup(testCommand)), (.pr, setup(#"^gh\s+pr\s+create\b"#)), (.merge, setup(#"^gh\s+pr\s+merge\b"#)),
  ]

  /// A long turn is read again at every step it takes, and matching a command or reading a test's output is the slow part.
  private struct Memo: Sendable {
    var matches: [String: ProofCheckMatch?] = [:]
    var results: [String: (passed: Bool?, failed: Int?)] = [:]
  }
  private static let memo = OSAllocatedUnfairLock(initialState: Memo())

  private static func match(_ stage: Stage, _ command: String) -> ProofCheckMatch? {
    let key = stage.rawValue + command
    if let known = memo.withLock({ $0.matches[key] }) { return known }
    let found = commands.first { $0.stage == stage }.flatMap { ProofMatcher.check(for: command, in: $0.setup) }
    memo.withLock {
      if $0.matches.count > 4000 { $0.matches = [:] }
      $0.matches[key] = .some(found)
    }
    return found
  }

  /// How a test run went, or nil when its output doesn't say.
  private static func outcome(_ row: TimelineRow, _ command: String, _ result: ToolResult) -> (passed: Bool?, failed: Int?) {
    if let known = memo.withLock({ $0.results[row.id] }) { return known }
    let counts = ProofMatcher.counts(in: result.output)
    let passed = match(.test, command).flatMap { ProofMatcher.result(of: $0, exitCode: result.exitCode, counts: counts) }.map { $0 == .passed }
    memo.withLock {
      if $0.results.count > 1000 { $0.results = [:] }
      $0.results[row.id] = (passed, counts.failed)
    }
    return (passed, counts.failed)
  }

  public static func stage(ofCommand command: String) -> Stage? {
    commands.first { match($0.stage, command) != nil }?.stage
  }

  /// The project's own source, not a note, a report or a scratch file.
  static func isCode(_ path: String) -> Bool {
    let ext = (path as NSString).pathExtension.lowercased()
    if ["/tmp/", "/private/", "/var/"].contains(where: path.hasPrefix) { return false }
    if ["html", "htm"].contains(ext) { return !path.hasPrefix("/") && !path.hasPrefix("~") }
    return !(ReplyFile.kind(ofPath: path) != nil || ["txt", "png", "jpg", "jpeg", "gif", "svg", "log"].contains(ext))
  }

  static func stage(of kind: ToolKind) -> Stage? {
    switch kind {
    case .edit(let path, _), .write(let path, _): isCode(path) ? .code : nil
    case .bash(let command, _): stage(ofCommand: command)
    default: nil
    }
  }

  /// For the board, which only knows the tool that runs: its name, and its path or command.
  public static func stage(of tool: RunningTool) -> Stage? {
    switch tool.name {
    case "Edit", "MultiEdit", "Write", "NotebookEdit": isCode(tool.detail) ? .code : nil
    case "Bash": stage(ofCommand: tool.detail)
    default: nil
    }
  }

  // MARK: The marks

  /// Code, Test, PR, Merge; empty for a turn that touches no code. `rows`: the turn's, its agents' too. `pr`: the session's.
  public static func steps(_ rows: [TimelineRow], checks: [ProofCheckRun], working: Bool, pr: BoardPR?) -> [Peek.Step] {
    let known = Dictionary(checks.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
    var files = Set<String>(), test = Peek.Step("Test", "", .none), opened: Int?, didOpen = false, didMerge = false, now: Stage?
    for row in rows {
      guard case .tool(_, let kind, let result, false) = row.kind, let stage = known[row.id] != nil ? .test : stage(of: kind) else { continue }
      guard let result else { if working { now = stage }; continue }
      switch (stage, kind) {
      case (.code, .edit(let path, _)) where !result.isError, (.code, .write(let path, _)) where !result.isError:
        files.insert(path)
        // What passed was the code before this change. What failed stays failed until it runs again.
        if test.state == .done { test = Peek.Step("Test", "", .none) }
      case (.test, .bash(let command, _)):
        let run = known[row.id].map { (passed: Bool?.some($0.ok), failed: $0.failed) } ?? outcome(row, command, result)
        test = Peek.Step("Test", run.passed == false ? run.failed.map { "\($0) failed" } ?? "failed" : "", run.passed.map { $0 ? .done : .bad } ?? .none)
      case (.pr, _) where !result.isError:
        didOpen = true
        opened = result.output.firstMatch(of: /\/pull\/(\d+)/).flatMap { Int($0.1) } ?? opened
      case (.merge, _) where !result.isError: didMerge = true
      default: break
      }
    }
    guard !files.isEmpty || test.state != .none || didOpen || didMerge || now != nil else { return [] }
    // A pull request that was merged before this turn is not where this turn's code goes.
    let pr = pr.flatMap { $0.merged && !didMerge && !files.isEmpty ? nil : $0 }
    let number = opened ?? pr?.number
    var steps = [
      Peek.Step("Code", files.isEmpty ? "" : "\(files.count) \(files.count == 1 ? "file" : "files")", files.isEmpty ? .none : .done),
      test,
      Peek.Step("PR", number.map { "#\($0)" } ?? "", pr.map { !$0.merged && $0.checks == .failing } == true ? .bad : number != nil || didOpen ? .done : .none),
      Peek.Step("Merge", "", didMerge || pr?.merged == true ? .done : .none),
    ]
    if let now, let index = Stage.allCases.firstIndex(of: now) { steps[index].state = .now }
    return steps
  }

  // MARK: Words

  /// "Editing tokens.ts", "Running the tests", or what Claude called the command.
  public static func words(_ kind: ToolKind, name: String) -> String {
    func file(_ path: String) -> String { (path as NSString).lastPathComponent }
    switch kind {
    case .read(let path): return "Reading \(file(path))"
    case .edit(let path, _): return "Editing \(file(path))"
    case .write(let path, _): return "Writing \(file(path))"
    case .search(let pattern, _): return "Searching for \(pattern)"
    case .task(let summary): return doing(summary)
    case .browser(let did, let detail): return capitalized(detail.isEmpty ? did : "\(did) \(detail)")
    case .web(let what):
      guard let host = URL(string: what)?.host() else { return "Searching the web for \(what)" }
      return "Reading \(host.replacing(/^www\./, with: ""))"
    case .bash(let command, let summary):
      switch stage(ofCommand: command) {
      case .test: return "Running the tests"
      case .pr: return "Opening the pull request"
      case .merge: return "Merging the pull request"
      default: break
      }
      if let summary, !summary.isEmpty { return doing(summary) }
      return "Running \(command.split(separator: "\n").first.map(String.init) ?? "a command")"
    case .other(let detail):
      // "mcp__minimax__text_to_audio" → "Text to audio".
      let tool = capitalized((name.components(separatedBy: "__").last ?? name).replacingOccurrences(of: "_", with: " "))
      return detail.isEmpty || detail.count > 60 || detail.contains("\n") ? tool : "\(tool): \(detail)"
    }
  }

  private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

  private static let verbs: Set<String> = [
    "add", "analyze", "apply", "build", "capture", "check", "clean", "clone", "collect", "commit", "compare", "compile", "confirm", "convert", "copy", "count",
    "create", "delete", "download", "draw", "examine", "explore", "extract", "fetch", "find", "fix", "format", "generate", "get", "inspect", "install", "launch",
    "list", "load", "look", "make", "measure", "merge", "move", "open", "print", "push", "read", "rebuild", "record", "remove", "rename", "render", "restart", "review",
    "run", "save", "scan", "search", "see", "show", "size", "start", "stop", "take", "test", "trace", "try", "update", "validate", "verify", "view", "wait", "watch", "write",
  ]

  /// "Build the app" → "Building the app": a command's description says what to do, the line says what happens.
  static func doing(_ text: String) -> String {
    let first = text.prefix { $0.isLetter }
    let verb = first.lowercased()
    guard verbs.contains(verb) else { return capitalized(text) }
    let stem = verb.hasSuffix("e") && !verb.hasSuffix("ee") ? String(verb.dropLast())
      : ["get", "run", "scan", "stop"].contains(verb) ? verb + String(verb.last!) : verb
    return capitalized(stem + "ing" + text.dropFirst(first.count))
  }
}
