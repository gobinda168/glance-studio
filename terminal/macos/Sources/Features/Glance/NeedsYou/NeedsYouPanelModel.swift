import Combine
import Foundation
import GlanceCore
import GlanceKit

/// What the Needs you panel shows and does. `NeedsYouRound` decides which session is up; this sends the answers, for the
/// session and dialog on screen only.
@MainActor
final class NeedsYouPanelModel: ObservableObject {
    enum Explanation: Equatable { case none, running(String), done(String), failed(String) }

    @Published private(set) var round = NeedsYouRound()
    @Published private(set) var settled = false
    /// Something else just came up on screen: nothing can be answered for a moment.
    @Published private(set) var isPaused = false
    /// An answer's keys are going.
    @Published private(set) var isSending = false
    @Published private(set) var explanation = Explanation.none
    /// What just happened ("Sent to …", "Answered elsewhere"), and why the last answer didn't go.
    @Published private(set) var note: String?
    @Published private(set) var problem: String?
    @Published var draft = "" { didSet { BoardActions.drafts[draftKey] = draft.isEmpty ? nil : draft } }
    /// The field takes the keyboard when it appears: only after something the user did here. When another session comes up by
    /// itself they may be typing, and words meant for the last one mustn't land in this one.
    private(set) var wantsField = false
    /// Counts up to ask the field for the keyboard; `leaveField` takes it away.
    @Published private(set) var focusField = 0
    @Published private(set) var leaveField = 0

    /// Everything is answered: the window closes itself after a moment.
    var onEmpty: (() -> Void)?
    private var items: [NeedsYouItem] = []
    private var watches: [AnyCancellable] = []
    private var explain: ClaudeOneShot.Run?
    private var closing: DispatchWorkItem?
    private var draftKey = ""

    var item: NeedsYouItem? { round.current }

    func start() {
        wantsField = true
        (round, note, problem, isSending) = (NeedsYouRound(), nil, nil, false)
        let board = BoardModel.shared
        settled = board.settled
        watches = [board.$settled.sink { [weak self] in self?.settled = $0 },
                   board.$calls.sink { [weak self] in self?.update($0) }]
    }

    func stop() {
        watches = []
        closing?.cancel()
        stopExplaining()
        NeedsYouCards.releaseKeys()
    }

    private func update(_ items: [NeedsYouItem]) {
        self.items = items
        let before = round.current?.mark
        change { round in
            if round.update(items, now: Date()), !isSending { note = "Answered elsewhere" }
        }
        if before != nil, round.current?.mark != before {
            wantsField = false
            leaveField += 1
        }
    }

    /// Every change of the round goes through here: what belonged to the last thing on screen ends with it.
    private func change(_ body: (inout NeedsYouRound) -> Void) {
        let before = round.current?.mark
        var next = round
        body(&next)
        // Before the redraw: a field on its way in asks this.
        if next.current?.mark != before, before != nil { wantsField = false }
        if next != round { round = next }
        if round.current?.mark != before {
            stopExplaining()
            problem = nil
            draftKey = round.current?.draftKey ?? ""
            draft = BoardActions.drafts[draftKey] ?? ""
        }
        checkPause()
        holdKeys()
    }

    private func checkPause() {
        let paused = round.isPaused(Date())
        guard paused != isPaused else { return }
        isPaused = paused
        guard paused else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + NeedsYouRound.pause + 0.02) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isPaused = false
                self.checkPause()
            }
        }
    }

    // MARK: Moving

    func go(_ step: Int) { move { $0.move(step, now: Date()) } }
    func pick(_ id: String) { move { $0.pick(id, now: Date()) } }
    func putOff() { move { $0.putOff(now: Date()) } }

    private func move(_ body: (inout NeedsYouRound) -> Void) {
        guard !isSending else { return }
        note = nil
        change(body)
        takeField()
    }

    private func takeField() {
        wantsField = true
        focusField += 1
    }

    // MARK: Answering

    /// How the prompt on screen can be answered here; nil when there is none.
    var way: BoardPromptGuard.Way? { item?.way }
    var answers: [PendingPrompt.Shown] { item?.answers ?? [] }
    var canSubmit: Bool { item?.canSubmit ?? false }
    /// Words can go to it: a reply, or a prompt's own text.
    var takesText: Bool { item?.takesText ?? false }

    /// ⌥1–4 from any app: only as many as the prompt has, and the keys do nothing on a plain reply.
    private func holdKeys() {
        // By the number each row shows, not its place among the rows.
        NeedsYouCards.holdKeys(choices: min((answers.map(\.position).max() ?? -1) + 1, 4)) { [weak self] number in
            guard let self, let row = self.answers.first(where: { $0.position == number }) else { return }
            self.answer(row.answer)
        }
    }

    func answer(_ answer: PromptAnswer) {
        // The clock, not `isPaused`: a key can come before the redraw.
        guard let item, let prompt = item.prompt, !isSending, !round.isPaused(Date()) else { return }
        isSending = true
        (note, problem) = (nil, nil)
        BoardActions.answerInPanel(prompt, answer, on: item.session) { [weak self] result in
            guard let self else { return }
            if result == .sent, case .toggle = answer { return self.ticked() }
            self.isSending = false
            switch result {
            case .sent: self.sent(item)
            case .changed: self.failed("That prompt changed, so nothing was sent.", item)
            case .failed: self.failed("Couldn't answer that prompt. Open the session to answer it there.", item)
            }
        }
    }

    /// The box is drawn again before anything else can be pressed: a second click would untick it, and Submit goes only with
    /// the ticks on screen.
    private func ticked() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                NeedsYouStudio.shared.refresh()
                BoardModel.shared.rebuild()
                self?.isSending = false
            }
        }
    }

    func send() {
        let text = BoardReply.sanitized(draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let item, takesText, !text.isEmpty, !isSending, !round.isPaused(Date()) else { return }
        // One line: a line break would send the first half.
        if item.prompt != nil { return answer(.note(text.split(whereSeparator: \.isNewline).joined(separator: " "))) }
        isSending = true
        (note, problem) = (nil, nil)
        BoardActions.send(text, to: item.session) { [weak self] result in
            guard let self else { return }
            self.isSending = false
            switch result {
            case .sent: self.sent(item)
            case .refused: self.failed("Couldn't reach that tab. Nothing was sent.", item)
            case .held: self.failed("Your text may be on that tab's line, not sent. Open the session to finish it.", item)
            }
        }
    }

    private func sent(_ item: NeedsYouItem) {
        BoardActions.drafts[item.draftKey] = nil
        change { $0.answered(item, now: Date()) }
        note = "Sent to \(item.title)"
        takeField()
        // If the answer did nothing, the session is still there and comes back.
        DispatchQueue.main.asyncAfter(deadline: .now() + NeedsYouRound.sentLimit + 0.1) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.watches.isEmpty else { return }
                self.update(self.items)
            }
        }
        guard round.current == nil else { return }
        closing?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.settled, self.round.current == nil else { return }
                self.onEmpty?()
            }
        }
        closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }

    private func failed(_ why: String, _ item: NeedsYouItem) {
        // The next one may be up already; its box mustn't say this.
        if round.current?.id == item.id { problem = why } else { note = "Not sent to \(item.title)" }
    }

    func show(problem: String) { self.problem = problem }

    // MARK: Explain

    /// The only thing here that runs Claude, and only when pressed.
    func explainSimply() {
        guard let item, explanation == .none || isFailed else { return }
        let mark = item.mark
        explanation = .running("")
        explain = ClaudeRunner.run(prompt: NeedsYouExplain.prompt(item), tools: [], model: nil) { [weak self] event in
            guard let self, self.item?.mark == mark else { return }
            switch event {
            case .text(let piece):
                if case .running(let text) = self.explanation { self.explanation = .running(text + piece) }
            case .tool: break
            case .done(let text): self.explanation = .done(text)
            case .failed(let why): self.explanation = .failed(why)
            }
        }
    }

    private var isFailed: Bool { if case .failed = explanation { true } else { false } }

    private func stopExplaining() {
        explain?.cancel()
        explain = nil
        if explanation != .none { explanation = .none }
    }
}
