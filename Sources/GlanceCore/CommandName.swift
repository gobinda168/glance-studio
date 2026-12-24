import Darwin
import Foundation

/// A running process's executable and arguments, read with `sysctl(KERN_PROCARGS2)`.
public enum ProcessArguments {
  public static func parse(_ data: Data) -> (executable: String, arguments: [String])? {
    split(data).map { ($0.executable, $0.arguments) }
  }

  /// Which Claude session a process came from: Claude Code's id and the Claude app's own.
  struct ClaudeIDs: Equatable {
    var session: String?
    var app: String?
    /// Claude runs it for itself: an MCP server or a hook. It gives those a variable no command gets.
    var isHelper = false
  }

  /// The rest of an environment holds keys and tokens: it is never kept, logged or shown.
  static func claudeIDs(_ data: Data) -> ClaudeIDs {
    let environment = split(data)?.environment ?? []
    func value(_ name: String) -> String? { environment.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) }.flatMap { $0.isEmpty ? nil : $0 } }
    return ClaudeIDs(session: value("CLAUDE_CODE_SESSION_ID"), app: value("CLAUDE_CODE_HOST_SESSION_ID"), isHelper: value("CLAUDE_PROJECT_DIR") != nil)
  }

  private static func split(_ data: Data) -> (executable: String, arguments: [String], environment: [String])? {
    guard data.count > 4 else { return nil }
    let argc = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int32.self) })
    guard argc >= 0 else { return nil }
    let bytes = [UInt8](data)

    func string(at start: Int) -> (value: String, next: Int)? {
      guard start < bytes.count else { return nil }
      var end = start
      while end < bytes.count, bytes[end] != 0 { end += 1 }
      return (String(decoding: bytes[start..<end], as: UTF8.self), end + 1)
    }

    guard let executable = string(at: 4) else { return nil }
    var index = executable.next
    while index < bytes.count, bytes[index] == 0 { index += 1 }
    var arguments: [String] = []
    while arguments.count < argc, let argument = string(at: index) {
      arguments.append(argument.value)
      index = argument.next
    }
    var environment: [String] = []
    while let variable = string(at: index), !variable.value.isEmpty {
      if ["CLAUDE_CODE_SESSION_ID=", "CLAUDE_CODE_HOST_SESSION_ID=", "CLAUDE_PROJECT_DIR="].contains(where: variable.value.hasPrefix) { environment.append(variable.value) }
      index = variable.next
    }
    return (executable.value, arguments, environment)
  }

  public static func read(pid: Int) -> (executable: String, arguments: [String])? { raw(pid: pid).flatMap(parse) }

  static func raw(pid: Int) -> Data? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, Int32(truncatingIfNeeded: pid)]
    var size = 0
    guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0 else { return nil }
    return Data(buffer.prefix(size))
  }
}

/// The sidebar's "running command" chip.
public enum CommandName {
  private static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "csh", "nu", "xonsh", "elvish"]

  public static func chip(
    executable: String,
    arguments: [String],
    loginShell: String? = ProcessInfo.processInfo.environment["SHELL"],
    limit: Int = 28
  ) -> String? {
    let program = name(of: arguments.first ?? executable)
    if shells.contains(program) { return nil }
    if let loginShell, name(of: loginShell) == program { return nil }
    let shown = [program] + ChannelLaunch.hidingFlag(arguments: Array(arguments.dropFirst())).map { $0.hasPrefix("/") ? (($0 as NSString).lastPathComponent) : $0 }
    let text = shown.joined(separator: " ")
    return text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
  }

  /// Whether the program is a shell: one of the usual ones, or the login shell.
  public static func isShell(executable: String, arguments: [String], loginShell: String? = ProcessInfo.processInfo.environment["SHELL"]) -> Bool {
    let program = name(of: arguments.first ?? executable)
    if shells.contains(program) { return true }
    return loginShell.map { name(of: $0) == program } ?? false
  }

  /// A program's name; a login shell's argv[0] carries a leading "-" (`-zsh`).
  static func name(of path: String) -> String {
    let base = (path as NSString).lastPathComponent
    return base.hasPrefix("-") ? String(base.dropFirst()) : base
  }
}
