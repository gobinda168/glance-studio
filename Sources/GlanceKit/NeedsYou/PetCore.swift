import Combine
import CryptoKit
import Foundation
import GlanceCore

/// The upgraded pet core: downloads the small model once, checks it, and keeps `llama-server` running with it while it's on.
///
/// shortcut: runs Homebrew's `llama-server`, so only a Mac with llama.cpp has this; link llama.cpp in before it leaves
/// development builds.
@MainActor
public final class PetCore: ObservableObject {
  public static let shared = PetCore()

  public enum State: Equatable { case absent, downloading(Double), failed(String), ready }

  @Published public private(set) var state: State
  /// The feature is on in this build, and the pet shows. Set by the app.
  public var isAllowed = false { didSet { if isAllowed != oldValue { sync() } } }

  private var download: URLSessionDownloadTask?
  private var progress: NSKeyValueObservation?
  private var server: Process?
  private var port = 0
  private let key = UUID().uuidString
  private var restarts = 0

  nonisolated static var folder: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Glance/PetCore", isDirectory: true)
  }
  nonisolated static var model: URL { folder.appendingPathComponent(PetCoreModel.file) }

  private static let runner = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"].first { FileManager.default.isExecutableFile(atPath: $0) }
  public static var canRun: Bool { runner != nil }

  private init() { state = FileManager.default.fileExists(atPath: Self.model.path) ? .ready : .absent }

  public var isOn: Bool { isAllowed && Prefs.petCoreOn && state == .ready && Self.canRun }

  public func toggle() {
    Prefs.petCoreOn.toggle()
    sync()
    OrbAssistant.shared.characterChanged()
  }

  // MARK: The model

  /// Only when the user asks. `done` says whether it worked.
  public func upgrade(_ done: @escaping @MainActor (Bool) -> Void) {
    if case .downloading = state { return }
    state = .downloading(0)
    let task = URLSession.shared.downloadTask(with: PetCoreModel.url) { file, response, error in
      // The file is gone when this returns, so it is checked and moved here.
      let problem = Self.keep(file, status: (response as? HTTPURLResponse)?.statusCode, error: error)
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self.progress = nil
          self.download = nil
          self.state = problem.map(State.failed) ?? .ready
          if problem == nil {
            Prefs.petCoreOn = true
            self.sync()
            OrbAssistant.shared.characterChanged()
          }
          done(problem == nil)
        }
      }
    }
    progress = task.progress.observe(\.fractionCompleted) { progress, _ in
      let part = progress.fractionCompleted
      DispatchQueue.main.async {
        MainActor.assumeIsolated { if case .downloading = PetCore.shared.state { PetCore.shared.state = .downloading(part) } }
      }
    }
    download = task
    task.resume()
  }

  /// Puts the download in its place if it is the file we know; else says what was wrong.
  nonisolated static func keep(_ file: URL?, status: Int?, error: Error?, sha256: String = PetCoreModel.sha256, at place: URL = PetCore.model) -> String? {
    if let error { return error.localizedDescription }
    guard let file, status == 200 else { return "Hugging Face answered \(status ?? 0)." }
    do {
      let digest = SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
      guard digest == sha256 else { return "The downloaded file isn't the one expected." }
      let files = FileManager.default
      try files.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
      if files.fileExists(atPath: place.path) { try files.removeItem(at: place) }
      try files.moveItem(at: file, to: place)
      return nil
    } catch { return error.localizedDescription }
  }

  // MARK: Running

  private func sync() {
    if isOn { start() } else { stop() }
  }

  private func start() {
    guard server == nil, let runner = Self.runner, let port = Self.freePort() else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: runner)
    process.arguments = ["-m", Self.model.path, "--host", "127.0.0.1", "--port", "\(port)", "-c", "2048", "-np", "1",
                         "--no-webui", "--offline", "--sleep-idle-seconds", "300"]
    // Not an argument: those show in `ps`.
    process.environment = ProcessInfo.processInfo.environment.merging(["LLAMA_API_KEY": key]) { $1 }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { ended in DispatchQueue.main.async { MainActor.assumeIsolated { PetCore.shared.ended(ended) } } }
    do { try process.run() } catch { return NSLog("Glance: the pet core didn't start: \(error)") }
    LiveProcesses.add(process)
    (server, self.port) = (process, port)
  }

  private func stop() {
    restarts = 0
    guard let server else { return }
    self.server = nil
    LiveProcesses.remove(server)
    if server.isRunning { server.terminate() }
  }

  private func ended(_ process: Process) {
    LiveProcesses.remove(process)
    guard process === server else { return }
    server = nil
    restarts += 1
    // Another program took the port, or it crashed. Without it the pet has its own lines and Claude.
    if isOn, restarts <= 3 { start() }
  }

  private static func freePort() -> Int? {
    let socket = socket(AF_INET, SOCK_STREAM, 0)
    guard socket >= 0 else { return nil }
    defer { close(socket) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let found = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0 }
    }
    return found ? Int(UInt16(bigEndian: address.sin_port)) : nil
  }

  // MARK: Talking

  func takes(_ words: String) -> Bool { isOn && PetSmallTalk.isAll(of: words, name: Prefs.petName) }

  /// Its answer to small talk; nil when it has none fit to say.
  func reply(to words: String) async -> String? {
    await write(PetCorePrompt.reply(to: words, name: Prefs.petName, nature: Prefs.petNature), stop: ["\n", "Friend:"], heat: 0.6)
  }

  /// A fresh remark, or one of the pet's own when the model has none; nil without the core.
  public func remark(on event: PetEvent) async -> String? {
    guard isOn else { return nil }
    return await write(PetCorePrompt.remark(event, name: Prefs.petName, nature: Prefs.petNature), stop: ["\"", "\n"], heat: 0.8) ?? event.lines.randomElement()
  }

  /// Three tries, together under a second: many lines are no good, and one takes about a tenth.
  private func write(_ prompt: String, stop: [String], heat: Double) async -> String? {
    guard server != nil, let url = URL(string: "http://127.0.0.1:\(port)/completion") else { return nil }
    let end = Date().addingTimeInterval(1)
    for _ in 0..<3 where Date() < end {
      var request = URLRequest(url: url, timeoutInterval: end.timeIntervalSinceNow)
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
      request.httpBody = try? JSONSerialization.data(withJSONObject: [
        "prompt": prompt, "n_predict": 32, "temperature": heat, "top_p": 0.9, "min_p": 0.08, "repeat_penalty": 1.1, "stop": stop,
      ] as [String: Any])
      guard let (data, _) = try? await URLSession.shared.data(for: request),
            let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let text = answer["content"] as? String else { return nil }
      if let line = PetCorePrompt.clean(text) { return line }
    }
    return nil
  }
}
