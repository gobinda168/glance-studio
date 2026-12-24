import AppKit
import GlanceCore
import GlanceKit

/// An editor tab (Razor Code), as links and Claude's marks see it.
@MainActor
protocol EditorTab: GlanceTabController, Sendable {
    var root: String { get }
    func openFile(_ relative: String, line: Int?, column: Int?)
    func showClaudeChanges(_ marks: [String: [LineMark]])
    /// The files Claude edited in the latest session, relative to the root (the Changes views mark them).
    func showClaudeFiles(_ paths: [String])
}

/// Opening and finding editor tabs.
@MainActor
enum EditorTabs {
    static func all() -> [any EditorTab] {
        GlanceTabHost.controllers(kind: RazorWindowController.kind).compactMap { $0 as? any EditorTab }
    }

    /// The project's tab in `parent`'s window, made if needed (always made when `reuse` is off, as File › New Editor
    /// Tab does). A link to one of the project's files goes there too.
    @discardableResult
    static func open(root: String, from parent: NSWindow?, reuse: Bool = true) -> (any EditorTab)? {
        GlanceTabHost.open(kind: RazorWindowController.kind, key: root, from: parent, reuse: reuse) {
            RazorWindowController(root: root)
        }
    }
}
