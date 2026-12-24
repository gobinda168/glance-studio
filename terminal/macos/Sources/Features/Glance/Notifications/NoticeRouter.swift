import AppKit
import GlanceCore
import GlanceKit

/// Where a notice's Open goes (spec 2026-10-09-notifications-design.md): a pull request or issue in the PR manager
/// (never github.com), a Slack workspace's tab, the terminal it came from, or the meeting's link.
@MainActor
enum NoticeRouter {
    static func open(_ notice: Notice) {
        // The Develop menu's test notice goes nowhere.
        guard notice.meta["test"] == nil else { return }
        let window = SettingsTabController.frontWindow
        NSApp.activate(ignoringOtherApps: true)
        switch notice.target {
        case .pullRequest(let repository, let number, let path, let line):
            guard let controller = PullRequestWindowController.open(repository: repository, number: number,
                                                                    root: nil, from: window) else { return }
            if let path {
                controller.reviewChanges(path: path, focus: line.map { ReviewThreads.Anchor(side: .right, line: $0) })
            }
        case .issue(let repository, let number):
            _ = PullRequestWindowController.open(repository: repository, number: number, root: nil, from: window)
        case .slack(let team, let notificationID, _):
            BrowserTabController.openSlack(teamID: team, from: window)
            if let notificationID {
                NotificationCenter.default.post(name: .init("dev.glance.slackNoticeClick"), object: nil,
                                                userInfo: ["team": team, "id": notificationID])
            }
        case .terminal(let surface, let cwd):
            focusTerminal(surface: surface, cwd: cwd)
            // A `tell` made while Studio was behind: its card shows.
            if notice.meta[ChannelNotices.openCardMeta] != nil { GlanceTerminalHost.shared.showCard() }
        case .meeting(_, let joinURL):
            if let joinURL { NSWorkspace.shared.open(joinURL) }
        case .link(let url):
            NSWorkspace.shared.open(url)
        case .none:
            break
        }
    }

    /// The split the notice came from (by its id), focused in its window, tab and pane. A closed one only beeps:
    /// another split in its folder is another session. Without an id, the first split in `cwd` (or a folder inside it).
    private static func focusTerminal(surface: String?, cwd: String?) {
        if let surface {
            guard let view = UUID(uuidString: surface).flatMap({ (NSApp.delegate as? AppDelegate)?.findSurface(forUUID: $0) })
            else { return NSSound.beep() }
            return focus(view)
        }
        guard let cwd else { return }
        let controllers = TerminalController.all
        // The split in front of each window first, then the rest; the folder itself before one inside it.
        let views = controllers.compactMap(\.focusedSurface)
            + controllers.flatMap { controller in controller.surfaceTree.filter { $0 !== controller.focusedSurface } }
        let inside = cwd.hasSuffix("/") ? cwd : cwd + "/"
        if let view = views.first(where: { $0.pwd == cwd }) ?? views.first(where: { $0.pwd?.hasPrefix(inside) == true }) {
            focus(view)
        }
    }

    /// Brings a split to the front: its window tab, its pane, then the keyboard. The window comes from the tab that owns
    /// the split, as a split that isn't drawn (another pane tab, minimized, behind a zoomed one) is in no window.
    static func focus(_ view: Ghostty.SurfaceView) {
        guard let controller = TerminalController.all.first(where: { $0.surfaceTree.contains { $0 === view } }),
              let window = controller.window else { return }
        if let zoomed = controller.surfaceTree.zoomed, zoomed.node(view: view) == nil {
            controller.surfaceTree = SplitTree(root: controller.surfaceTree.root, zoomed: nil)
        }
        PaneLayoutModel.show(view, panes: controller.surfaceTree.map(\.id))
        window.tabGroup?.selectedWindow = window
        // Ordering a tab front in native full screen sends the window off its Space (see StripSwitch).
        if window.styleMask.contains(.fullScreen) { window.makeKey() } else { window.makeKeyAndOrderFront(nil) }
        Ghostty.moveFocus(to: view)
    }
}
