import AppKit
import GlanceCore
import GlanceKit
import SwiftUI

/// Questions about the terminal's session, beside it (spec 2026-12-24-calm-hyperviz-design.md §C). Claude runs only when a
/// question is sent, on a copy of the session (`SideChat`). The conversation lasts as long as the terminal, or until its
/// session is another one. Replica: design-system/glance/prototype/calm.js.
@MainActor
final class SideChatModel: ObservableObject {
    @Published private(set) var talk = SideTalk()
    @Published var draft = ""
    /// Counts requests for the field to take the keyboard.
    @Published var focus = 0
    /// Why an answer couldn't be put in the session.
    @Published var notice: String?
    private var session: String?
    private var copy: InlineAskSessions?
    /// How long the transcript was when the copy was made: once it has grown, the copy is out of date.
    private var copied: UInt64 = 0
    private static let id = "side"
    private static let tail: UInt64 = 1 << 20

    /// Another session in this terminal starts another conversation.
    func follow(_ link: SessionLink?) {
        guard let link, link.sessionID != session else { return }
        stop()
        (session, talk, notice) = (link.sessionID, SideTalk(), nil)
    }

    func send(about link: SessionLink) {
        follow(link)
        guard talk.ask(draft), let question = talk.turns.last?.question else { return }
        (draft, notice) = ("", nil)
        let asked = talk.turns.count
        let prompts = NeedsYouStudio.shared.prompt(forSurface: link.surface) != nil
        Task {
            let (size, working) = await Task.detached { Self.look(link.transcriptPath) }.value
            // Stopped, or another session, while the file was read.
            guard session == link.sessionID, talk.turns.count == asked, talk.isBusy else { return }
            if let copy, size == copied { return copy.followUp(id: Self.id, question: question) }
            copy?.stopAll()
            let next = InlineAskSessions(folder: link.cwd ?? NSHomeDirectory(), arguments: SideChat.arguments(transcript: link.transcriptPath)) { [weak self] event, _ in
                self?.talk.receive(event)
            }
            (copy, copied) = (next, size)
            next.start(InlineAsk.Request(id: Self.id, path: "", start: 0, end: 0, text: "", before: "", after: "", question: question)) { [weak self] question in
                self?.talk.message(question, state: prompts ? .prompting : working ? .working : .waiting) ?? question
            }
        }
    }

    /// The answer so far stays. The next question gets a new copy.
    func stop() {
        copy?.stopAll()
        copy = nil
        talk.stop()
    }

    private nonisolated static func look(_ path: String) -> (size: UInt64, working: Bool) {
        guard let file = FileHandle(forReadingAtPath: path) else { return (0, false) }
        defer { try? file.close() }
        let size = (try? file.seekToEnd()) ?? 0
        try? file.seek(toOffset: size > tail ? size - tail : 0)
        let lines = String(decoding: (try? file.readToEnd()) ?? Data(), as: UTF8.self).split(separator: "\n").dropFirst(size > tail ? 1 : 0)
        var timeline = SessionTimeline(root: nil)
        timeline.ingest(lines: lines.map(String.init))
        _ = timeline.stopIfIdle(transcript: path)
        return (size, timeline.live.working)
    }

    /// Into the message field of what is on show, Hyperviz or the terminal. The user sends it.
    func put(_ answer: String, into surface: Ghostty.SurfaceView, of controller: BaseTerminalController?) {
        notice = nil
        if let controller, controller.glanceMode {
            controller.glanceSessionModel(for: surface.id).composerAddition = answer
            return
        }
        // Text pasted over a question could pick one of its answers, and into a shell it would be a command.
        guard NeedsYouStudio.shared.prompt(forSurface: surface.id) == nil else {
            notice = "Claude waits for an answer in the terminal. Give that first."
            return
        }
        guard let model = surface.surfaceModel, let pid = model.foregroundPID, let process = ProcessArguments.read(pid: pid),
              case .running("claude") = TerminalProgram.state(executable: process.executable, arguments: process.arguments) else {
            notice = "Claude isn't running in the terminal now."
            return
        }
        model.sendText(answer)
        controller?.window?.makeFirstResponder(surface)
    }
}

struct SideChatView: View {
    let column: BrowserColumnModel
    @ObservedObject var side: SideChatModel
    @State private var link: SessionLink?
    /// Claude writes the transcript at the first message.
    @State private var hasBegun = false

    var body: some View {
        VStack(spacing: 0) {
            if side.talk.turns.isEmpty {
                SideChatEmpty(ready: link != nil && hasBegun).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(side.talk.turns) { turn in
                            SideTurnView(turn: turn, open: { SessionTimelineView.openLink($0, window: column.window, directory: link?.cwd, terminal: column.surface?.id) }) {
                                if let surface = column.surface { side.put(turn.answer, into: surface, of: column.controller) }
                            }
                        }
                    }
                    .padding(16)
                }
                .defaultScrollAnchor(.bottom)
            }
            if let notice = side.notice {
                Text(notice).font(.studio(12, .medium)).foregroundStyle(StudioColors.amber)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
            }
            SideChatField(side: side, ready: link != nil && hasBegun) { if let link { side.send(about: link) } }
                .padding(.horizontal, 12).padding(.bottom, 12)
        }
        .background(StudioColors.background)
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: .glanceSessionLinksChanged)) { _ in look() }
        // A first message writes the file without any news of the link.
        .task(id: link?.sessionID) {
            while !Task.isCancelled, !hasBegun {
                try? await Task.sleep(for: .seconds(2))
                look()
            }
        }
    }

    private func look() {
        link = column.surface.flatMap { GlanceTerminalHost.shared.sessionLink(for: $0.id) }
        hasBegun = link.map { FileManager.default.fileExists(atPath: $0.transcriptPath) } ?? false
        side.follow(link)
    }
}

struct SideChatEmpty: View {
    let ready: Bool

    var body: some View {
        VStack(spacing: 6) {
            StudioIcon(.sideChat, size: 20).foregroundStyle(StudioColors.muted).padding(.bottom, 4)
            Text("Ask without interrupting").font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink)
            Text(ready ? "Knows what this session did. Nothing here reaches it unless you send it." : "Start Claude in this terminal and send it a message first.")
                .font(.studio(12.5)).foregroundStyle(StudioColors.muted).multilineTextAlignment(.center).frame(maxWidth: 240)
        }
        .padding(16)
    }
}

struct SideTurnView: View {
    let turn: SideTalk.Turn
    let open: (URL) -> Void
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(turn.question)
                .font(.studio(13)).lineSpacing(4).foregroundStyle(StudioColors.body).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.card))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
            if !turn.answer.isEmpty { GlanceMarkdown(markdown: turn.answer, size: 13.5, lineSpacing: 5, open: open) }
            if !turn.isOver {
                HStack(spacing: 8) {
                    TimelineSpinner()
                    Text(turn.doing ?? (turn.answer.isEmpty ? "Reading the session" : "Writing")).font(.studio(12)).foregroundStyle(StudioColors.muted).lineLimit(1).truncationMode(.middle)
                }
            } else if let failure = turn.failure {
                Text(failure).font(.studio(12.5)).foregroundStyle(StudioColors.danger).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else if turn.answer.isEmpty {
                Text("Stopped").font(.studio(12)).foregroundStyle(StudioColors.muted)
            } else {
                StudioButton(title: "Send to the session", icon: .arrowLeft, style: .quiet, height: 26, action: send)
                    .help("Puts it in the session's message field. You send it.")
                    .padding(.leading, -12)
            }
        }
    }
}

struct SideChatField: View {
    @ObservedObject var side: SideChatModel
    let ready: Bool
    let send: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let busy = side.talk.isBusy, empty = side.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(alignment: .bottom, spacing: 6) {
            TextField("Ask about this session", text: $side.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.studio(13)).foregroundStyle(StudioColors.ink)
                .lineLimit(1...6).focused($focused).onSubmit { if !busy { send() } }
                .padding(.vertical, 5)
            Button { busy ? side.stop() : send() } label: {
                Image(systemName: busy ? "stop.fill" : "arrow.up").font(.system(size: busy ? 10 : 12, weight: .bold)).foregroundStyle(StudioColors.onCoral)
                    .frame(width: 26, height: 26).background(Circle().fill(StudioColors.coral))
            }
            .buttonStyle(.plain).disabled(!busy && empty).opacity(!busy && empty ? 0.4 : 1)
            .help(busy ? "Stop" : "Send (↩)").accessibilityLabel(busy ? "Stop" : "Send")
        }
        .padding(.leading, 12).padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
        .disabled(!ready).opacity(ready ? 1 : 0.6)
        // Only when asked: coming back to this terminal leaves the keyboard where it is.
        .onChange(of: side.focus) { _, wanted in if wanted > 0 { take() } }
        .onAppear { if side.focus > 0 { take() } }
    }

    private func take() {
        DispatchQueue.main.async { (side.focus, focused) = (0, true) }
    }
}
