import Combine
import Foundation
import GlanceCore
import GlanceKit

/// Sends what the user answers in the peek, for the session and dialog on screen only.
@MainActor
final class PeekAnswer: ObservableObject {
    @Published private(set) var isSending = false
    /// Something else just came up: a click on its way was meant for the one before.
    @Published private(set) var isPaused = false
    /// The answer's keys went; the dialog is about to go.
    @Published private(set) var sent = false
    @Published private(set) var problem: String?
    private var key: String?
    private var changedAt = Date.distantPast
    private var changes = 0

    /// Claude's words change all the time while it works, and a reply is for the session whatever they say. A prompt's
    /// answers are for that prompt.
    private static func key(_ item: NeedsYouItem) -> String {
        item.prompt == nil ? item.id : item.id + item.draftKey + (item.prompt?.screen.labels ?? []).joined(separator: "|")
    }

    func show(_ item: NeedsYouItem) {
        guard Self.key(item) != key else { return }
        key = Self.key(item)
        changedAt = Date()
        changes += 1
        (isPaused, sent, problem) = (true, false, nil)
        after(NeedsYouRound.pause) { $0.isPaused = false }
    }

    /// The clock, not `isPaused`: a click can come before the redraw.
    private func mayAnswer(_ item: NeedsYouItem) -> Bool {
        Self.key(item) == key && !isSending && !sent && Date().timeIntervalSince(changedAt) >= NeedsYouRound.pause
    }

    func answer(_ answer: PromptAnswer, for item: NeedsYouItem) {
        guard let prompt = item.prompt, mayAnswer(item) else { return }
        (isSending, problem) = (true, nil)
        BoardActions.answerInPanel(prompt, answer, on: item.session) { [weak self] result in
            if result == .sent, case .note = answer { BoardActions.drafts[item.draftKey] = nil }
            guard let self else { return }
            // The box is drawn again before anything else can be pressed: a second click would untick it.
            if result == .sent, case .toggle = answer {
                return self.after(0.15, always: true) {
                    NeedsYouStudio.shared.refresh()
                    BoardModel.shared.rebuild()
                    $0.isSending = false
                }
            }
            self.isSending = false
            guard self.key == Self.key(item) else { return }
            switch result {
            case .sent:
                self.sent = true
                // Still there after that: the keys did nothing, so its answers come back.
                self.after(NeedsYouRound.sentLimit) { $0.sent = false }
            case .changed: self.problem = "That prompt changed, so nothing was sent."
            case .failed: self.problem = "Couldn't answer that prompt. Open the session to answer it there."
            }
        }
    }

    /// `done` runs only when it went, so the field keeps what didn't.
    func send(_ words: String, for item: NeedsYouItem, done: @escaping () -> Void) {
        let text = BoardReply.sanitized(words).trimmingCharacters(in: .whitespacesAndNewlines)
        guard item.takesText, !text.isEmpty, mayAnswer(item) else { return }
        // One line: a line break would send the first half into the dialog. Its field goes with the dialog.
        if item.prompt != nil { return answer(.note(text.split(whereSeparator: \.isNewline).joined(separator: " ")), for: item) }
        (isSending, problem) = (true, nil)
        BoardActions.send(text, to: item.session) { [weak self] result in
            if result == .sent {
                BoardActions.drafts[item.draftKey] = nil
                done()
            }
            guard let self else { return }
            self.isSending = false
            // A held one says so by itself (`BoardActions.isHeld`).
            if result == .refused, self.key == Self.key(item) { self.problem = "Couldn't reach that tab. Nothing was sent." }
            if result != .sent { BoardModel.shared.rebuild() }
        }
    }

    /// Dropped when something else is on screen by then, unless `always`.
    private func after(_ delay: TimeInterval, always: Bool = false, _ run: @escaping @MainActor (PeekAnswer) -> Void) {
        let mine = changes
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, always || self.changes == mine else { return }
                run(self)
            }
        }
    }
}
