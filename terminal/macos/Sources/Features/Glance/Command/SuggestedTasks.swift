import GlanceCore
import GlanceKit
import SwiftUI

// Work Claude noticed on the way (spec 2026-12-24-calm-hyperviz-design.md §B). Replica: design-system/glance/prototype/calm.js.

@MainActor
enum SuggestedTasks {
    /// The main checkout of the repository a folder is in.
    static func project(of folder: String?) -> String? {
        guard let folder else { return nil }
        return WorktreesModel.shared.repos.first { repo in repo.main == folder || repo.worktrees.contains { folder == $0.path || folder.hasPrefix($0.path + "/") } }?.main
    }

    /// Makes it a task and opens its Start box, with what Claude wrote for it. Nothing runs before Start is pressed there.
    static func start(_ one: TaskSuggestion, from window: NSWindow?) {
        do {
            guard let id = try TaskActions.capture(one.task, project: one.project, source: "Claude") else { return }
            SuggestionStore.shared.remove(one.id)
            if window?.windowController is CommandTabController {
                BoardModel.shared.selection = id.uuidString
                BoardModel.shared.starting = id.uuidString
            } else {
                TaskActions.show(id.uuidString, start: true, from: window)
            }
        } catch {
            BoardModel.shared.notice = "Couldn't save the task: \(error.localizedDescription)"
        }
    }
}

/// Above the Inbox's tasks: the newest three, and the rest on a click.
struct SuggestedInbox: View {
    let list: [TaskSuggestion]
    let window: NSWindow?
    @State var open: String?
    @State private var all = false
    private static let few = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Suggested by Claude, \(list.count)")
                .font(.studio(12, .medium)).foregroundStyle(StudioColors.muted)
                .padding(.horizontal, 6).frame(height: 28)
                .accessibilityAddTraits(.isHeader)
            ForEach(all ? list : Array(list.prefix(Self.few))) { one in
                SuggestedRow(one: one, open: open == one.id, window: window) { open = open == one.id ? nil : one.id }
            }
            if list.count > Self.few {
                StudioButton(title: all ? "Show fewer" : "Show \(list.count - Self.few) more", style: .quiet, height: 26) { all.toggle() }
            }
            Rectangle().fill(StudioColors.line2).frame(height: 1).padding(.top, 4)
        }
    }
}

private struct SuggestedRow: View {
    let one: TaskSuggestion
    let open: Bool
    let window: NSWindow?
    let toggle: () -> Void
    @State private var hovering = false
    private let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            StudioIcon(.idea, size: 14).foregroundStyle(StudioColors.coralInk).padding(.top, 2)
            VStack(alignment: .leading, spacing: 8) {
                Button(action: toggle) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(one.title).font(.studio(13, .medium)).foregroundStyle(StudioColors.ink)
                            .lineLimit(open ? nil : 2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        if let project = one.project { Text(TaskBoard.name(ofProject: project)).font(.studio(11.5)).foregroundStyle(StudioColors.muted).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "expanded" : "collapsed")
                if open {
                    if !one.why.isEmpty {
                        Text(one.why).font(.studio(12.5)).foregroundStyle(StudioColors.body).lineSpacing(3)
                            .lineLimit(8).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { actions }
                        VStack(alignment: .leading, spacing: 6) { actions }
                    }
                }
            }
            BoardCardAction(icon: .close, title: "Dismiss", revealed: hovering || open) {
                SuggestionStore.shared.remove(one.id)
                BoardModel.shared.toast = BoardToast(text: "Dismissed: \(one.title)") { SuggestionStore.shared.restore(one) }
            }
            .padding(.vertical, -4).padding(.trailing, -4)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(shape.fill(StudioColors.card))
        .overlay(shape.strokeBorder(hovering ? StudioColors.line3 : StudioColors.line, lineWidth: 1))
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var actions: some View {
        let source = BoardModel.shared.tasks.contains { $0.sessions.contains { $0.id == one.session } }
        StudioButton(title: "Start", style: .primary, height: 28) { SuggestedTasks.start(one, from: window) }
            .help("Makes it a task and opens its Start box")
        StudioButton(title: "Where it came from", enabled: source, height: 28) { _ = TaskActions.peek(session: one.session, from: window) }
            .help(source ? "Shows the session beside the board" : "That session isn't on the board any more")
    }
}

/// Under the reply that made them, on the calm page.
struct SuggestedUnderReply: View {
    let session: String
    let since: Date?
    let window: NSWindow?
    @ObservedObject private var store = SuggestionStore.shared
    @State private var dismissed: TaskSuggestion?

    var body: some View {
        let list = store.list.items.filter { one in one.session == session && since.map { one.at >= $0 } ?? false }
        if !list.isEmpty || dismissed != nil {
            VStack(spacing: 4) {
                ForEach(list) { one in
                    HStack(spacing: 12) {
                        StudioIcon(.idea, size: 15).foregroundStyle(StudioColors.coralInk)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(one.title).font(.studio(13, .medium)).foregroundStyle(StudioColors.ink).lineLimit(1).truncationMode(.tail)
                            Text("Saved in your Inbox").font(.studio(12)).foregroundStyle(StudioColors.muted)
                        }
                        .help(one.why)
                        Spacer(minLength: 0)
                        StudioButton(title: "Start", style: .quiet, height: 28) { SuggestedTasks.start(one, from: window) }
                        BoardCardAction(icon: .close, title: "Dismiss", revealed: true) {
                            store.remove(one.id)
                            dismissed = one
                        }
                    }
                    .frame(minHeight: 40)
                }
                if let one = dismissed {
                    HStack(spacing: 12) {
                        Text("Dismissed: \(one.title)").font(.studio(12)).foregroundStyle(StudioColors.muted).lineLimit(1)
                        Spacer(minLength: 0)
                        StudioButton(title: "Undo", style: .quiet, height: 28) {
                            store.restore(one)
                            dismissed = nil
                        }
                    }
                }
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
            .padding(.top, 24)
        }
    }
}
