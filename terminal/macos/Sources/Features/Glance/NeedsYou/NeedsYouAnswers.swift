import GlanceCore
import GlanceKit

/// How a session's prompt can be answered from Glance: the Needs you panel and Command's peek go by the same rules.
@MainActor
extension NeedsYouItem {
    /// Nil when there is no prompt.
    var way: BoardPromptGuard.Way? { prompt.map { BoardPromptGuard.way($0, session: id) } }
    /// Without a plan's "Tell Claude what to change", which only opens its own text line: the field does all of that.
    var answers: [PendingPrompt.Shown] {
        way == .open ? [] : (prompt?.shownAnswers ?? []).filter { !$0.option.label.lowercased().hasPrefix("tell claude what to change") }
    }
    var canSubmit: Bool {
        guard way != .open, let prompt, prompt.screen.options.contains(where: { $0.checked != nil }) else { return false }
        return PromptKeys.keys(.submit, kind: prompt.kind, screen: prompt.screen) != nil
    }
    /// Words can go to it: a reply, or a prompt's own text.
    var takesText: Bool {
        guard let prompt else { return BoardActions.canReply(session) }
        return way != .open && PromptKeys.keys(.note("x"), kind: prompt.kind, screen: prompt.screen) != nil
    }
}
