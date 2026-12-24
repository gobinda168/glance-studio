import Darwin
import Foundation

/// A port on this Mac a process listens on, and the Claude session that left it there.
public struct LocalServer: Equatable, Sendable, Identifiable {
  public var pid: Int32
  /// When the process began, in microseconds: with `pid`, the one process and no later one with its number.
  public var started: Int64
  public var port: Int
  public var folder: String
  /// "vite", "node server.js".
  public var name: String
  /// `CLAUDE_CODE_SESSION_ID` and, from the Claude app, its own id (`CLAUDE_CODE_HOST_SESSION_ID`), which the process
  /// inherited. Without either it isn't one of Claude's.
  public var session: String?
  public var app: String?
  public var id: Int { port }
  public var isClaudes: Bool { session != nil || app != nil }
}

/// The dev servers of this user (spec 2026-12-24-command-peek-design.md §3). Blocking: never on the main thread.
public enum LocalServers {
  /// By port; of several processes on one port the oldest, which started the others.
  public static func read(pids: [Int32]? = nil) -> [LocalServer] {
    let home = NSHomeDirectory(), own = getpid()
    var byPort: [Int: LocalServer] = [:]
    for pid in pids ?? userProcesses() where pid != own {
      let ports = ports(of: pid)
      guard !ports.isEmpty, let started = started(pid), let folder = folder(of: pid), let raw = ProcessArguments.raw(pid: Int(pid)),
            let command = ProcessArguments.parse(raw),
            !isLeftOut(name: ProcessTree.name(of: pid) ?? "", folder: folder, executable: command.executable, home: home) else { continue }
      let ids = ProcessArguments.claudeIDs(raw)
      // An MCP server or a hook's.
      if ids.isHelper { continue }
      let name = CommandName.chip(executable: command.executable, arguments: command.arguments, loginShell: nil) ?? "server"
      for port in ports where byPort[port].map({ started < $0.started }) ?? true {
        byPort[port] = LocalServer(pid: pid, started: started, port: port, folder: folder, name: name, session: ids.session, app: ids.app)
      }
    }
    return byPort.values.sorted { $0.port < $1.port }
  }

  /// What listens and is no dev server: `claude`; Studio's own and browsers; and apps, which run in `/` or the Library. Docker has a session's id once Claude started it.
  static func isLeftOut(name: String, folder: String, executable: String, home: String) -> Bool {
    // The Claude app gives a session with no project a folder of its own in the Library.
    let isApps = (folder + "/").hasPrefix(home + "/Library/") && !folder.hasPrefix(home + "/Library/Application Support/Claude/scratch-workspaces/")
    return ProcessTree.claudeNames.contains(name) || folder == "/" || isApps
      || executable.contains("Glance Studio.app/") || executable.contains("Chrom")
  }

  /// The deepest of `paths` that `folder` is or is in.
  static func worktree(of folder: String, in paths: [String]) -> String? {
    paths.filter { holds($0, folder) }.max { $0.count < $1.count }
  }

  /// The folders of every process of this user that listens, whatever it is: none of them may be deleted. One whose folder
  /// can't be read isn't in here.
  public static func listening() -> [String] {
    let own = getpid()
    return userProcesses().compactMap { pid in pid == own || ports(of: pid).isEmpty ? nil : folder(of: pid) }
  }

  /// Whether anything that listens runs in `path` or below it.
  public static func runs(in path: String, _ listening: [String]? = nil) -> Bool { (listening ?? Self.listening()).contains { holds(path, $0) } }

  private static func holds(_ path: String, _ folder: String) -> Bool {
    let path = BoardWorktrees.key(path), folder = BoardWorktrees.key(folder)
    return folder == path || folder.hasPrefix(path + "/")
  }

  /// The same process still listens on the same port.
  public static func isRunning(_ server: LocalServer) -> Bool {
    started(server.pid) == server.started && ports(of: server.pid).contains(server.port)
  }

  /// Asks one of Claude's servers to quit, never more. False when it isn't that process on that port any more.
  public static func stop(_ server: LocalServer) -> Bool {
    server.isClaudes && isRunning(server) && kill(server.pid, SIGTERM) == 0
  }

  // MARK: The kernel

  static func started(_ pid: Int32) -> Int64? {
    ProcessTree.info(pid).map { Int64($0.kp_proc.p_un.__p_starttime.tv_sec) * 1_000_000 + Int64($0.kp_proc.p_un.__p_starttime.tv_usec) }
  }

  private static func userProcesses() -> [Int32] {
    let size = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
    guard size > 0 else { return [] }
    var pids = [Int32](repeating: 0, count: Int(size) / MemoryLayout<Int32>.stride + 32)
    let read = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<Int32>.stride))
    return pids.prefix(max(0, Int(read)) / MemoryLayout<Int32>.stride).filter { $0 > 0 }
  }

  private static func folder(of pid: Int32) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    let path = withUnsafePointer(to: &info.pvi_cdir.vip_path) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) } }
    return path.isEmpty ? nil : path
  }

  private static func ports(of pid: Int32) -> Set<Int> {
    let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
    guard size > 0 else { return [] }
    var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride + 8)
    let read = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * MemoryLayout<proc_fdinfo>.stride))
    var ports = Set<Int>()
    for file in files.prefix(max(0, Int(read)) / MemoryLayout<proc_fdinfo>.stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
      var socket = socket_fdinfo()
      let size = Int32(MemoryLayout<socket_fdinfo>.size)
      guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size, socket.psi.soi_kind == SOCKINFO_TCP,
            socket.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
      ports.insert(Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: socket.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport))))
    }
    return ports
  }
}
