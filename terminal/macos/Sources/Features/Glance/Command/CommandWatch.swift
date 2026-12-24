import Combine
import Foundation
import GlanceCore

/// The dev servers Claude left running and the agents at work, read every 5 seconds while Command is on screen.
@MainActor
final class CommandWatch: ObservableObject {
    static let shared = CommandWatch()

    struct Session: Sendable {
        let id: String
        let transcript: String
        /// Its `claude`.
        let pid: Int32
    }

    private static let interval: TimeInterval = 5
    /// A server that still listens this long after Stop is said to; it's never forced.
    private static let stopLimit: TimeInterval = 5

    private(set) var servers: [LocalServer] = []
    /// Where anything at all listens.
    private(set) var listening: [String] = []
    private(set) var agents: [String: [RunningAgent]] = [:]
    let changed = PassthroughSubject<Void, Never>()
    @Published private(set) var stopping: [LocalServer] = []
    /// Asked to stop, and still there.
    @Published private(set) var stuck: [LocalServer] = []
    private var sessions: (() -> [Session])?
    private var timer: Timer?
    private var reading = false

    func start(sessions: @escaping () -> [Session]) {
        self.sessions = sessions
        guard timer == nil else { return }
        read()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { _ in MainActor.assumeIsolated { CommandWatch.shared.read() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        (timer, sessions) = (nil, nil)
    }

    private func read() {
        guard !reading, let sessions = sessions?() else { return }
        reading = true
        Task {
            let (servers, listening, agents) = await Task.detached(priority: .utility) {
                (LocalServers.read(), LocalServers.listening().sorted(), Dictionary(sessions.map { ($0.id, RunningAgents.read(transcript: $0.transcript, claude: $0.pid)) }, uniquingKeysWith: { a, _ in a }).filter { !$0.value.isEmpty })
            }.value
            reading = false
            stuck.removeAll { !servers.contains($0) }
            guard servers != self.servers || listening != self.listening || agents != self.agents else { return }
            (self.servers, self.listening, self.agents) = (servers, listening, agents)
            changed.send()
        }
    }

    /// Asks it to quit, once it's checked to be the same process on the same port.
    func stop(_ server: LocalServer) {
        guard !stopping.contains(server) else { return }
        stopping.append(server)
        stuck.removeAll { $0 == server }
        Task {
            let asked = await Task.detached { LocalServers.stop(server) }.value
            let until = Date().addingTimeInterval(Self.stopLimit)
            var runs = asked
            while runs, Date() < until {
                try? await Task.sleep(for: .milliseconds(300))
                runs = await Task.detached { LocalServers.isRunning(server) }.value
            }
            stopping.removeAll { $0 == server }
            if !asked { BoardModel.shared.notice = "localhost:\(server.port) changed meanwhile. Nothing was stopped." }
            else if runs { stuck.append(server) }
            else { BoardModel.shared.toast = BoardToast(text: "Stopped localhost:\(server.port)") }
            read()
        }
    }
}
