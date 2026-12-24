import AppKit
import GlanceCore
import GlanceKit

/// Where a ticket goes: its page (in Studio's Browser when it's on a Jira site Studio knows), a task on the board, or a
/// terminal tab with Claude on it.
@MainActor
enum TicketRouter {
    static func open(_ ticket: Ticket) {
        guard let url = ticket.url else { return NSSound.beep() }
        let host = url.host?.lowercased()
        if let site = AtlassianSessions.shared.store.sites.first(where: { $0.jiraURL?.host?.lowercased() == host }),
           BrowserTabController.openAtlassian(site: site, product: .jira, url: url, from: NSApp.keyWindow) != nil {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Work on this (spec "Tickets page and side bar"), in the ticket's project: its GitHub repository's folder, else where
    /// it was last worked on, else one the user picks. With the tasks board, the ticket's task with its Start box open;
    /// without it, or outside git, a terminal tab with Claude started on the ticket.
    static func workOn(_ ticket: Ticket, near window: NSWindow?) {
        let tasksOn = StudioFeatures.shared.tasksOn
        if tasksOn, showTask(for: ticket, near: window) { return }
        guard let folder = folder(for: ticket) else { return }
        guard tasksOn else { return openTerminal(ticket, in: folder, near: window) }
        Task { @MainActor in
            // It may have been last worked on in a worktree: a task's project is the main checkout.
            guard let repo = await Task.detached(priority: .userInitiated, operation: { RepoLocation.find(cwd: folder) }).value else {
                return openTerminal(ticket, in: folder, near: window)
            }
            // Clicked twice: the first click made the task meanwhile.
            if showTask(for: ticket, near: window) { return }
            let words = TaskBoard.words(for: ticket)
            do {
                guard let id = try CaptureStore.shared.addTodo(words.title, source: nil, notes: words.notes) else { return }
                TaskStore.shared.setTicket(ticket.id, for: id)
                TaskStore.shared.setProject(NewWorktreeFlow.mainRoot(of: repo), for: id)
                _ = showTask(for: ticket, near: window)
            } catch {
                NewWorktreeFlow.report("Couldn't add \(ticket.key) to the board", error.localizedDescription)
            }
        }
    }

    /// The board at the ticket's open task: its Start box, or its card once it has a session. False when it has no task.
    private static func showTask(for ticket: Ticket, near window: NSWindow?) -> Bool {
        let info = TaskStore.shared.info
        guard let id = TaskBoard.openTask(forTicket: ticket.id, todos: CaptureStore.shared.todos, info: info) else { return false }
        TaskActions.show(id.uuidString, start: TaskStore.shared.info(id).sessions.isEmpty, from: window)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    private static func openTerminal(_ ticket: Ticket, in folder: String, near window: NSWindow?) {
        TicketService.shared.noteWorkOn(ticket.id, folder: folder)
        TabSidebarModel.openTerminalTab(cwd: folder, near: window, input: "claude \(quoted(prompt(ticket)))\n")
        NSApp.activate(ignoringOtherApps: true)
    }

    /// What Claude is told.
    static func prompt(_ ticket: Ticket) -> String {
        var text = "Work on \(ticket.key): \(ticket.title)."
        if let url = ticket.url { text += " \(url.absoluteString)" }
        return text + " Read the ticket with the tracker tools if you need its details."
    }

    /// Single-quoted for the shell: a ' inside becomes '\''.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func folder(for ticket: Ticket) -> String? {
        if let repository = ticket.repository, let folder = Prefs.repositoryFolders[repository],
           FileManager.default.fileExists(atPath: folder) {
            return folder
        }
        if let folder = TicketService.shared.lastFolder[ticket.id], FileManager.default.fileExists(atPath: folder) {
            return folder
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the project for \(ticket.key)"
        panel.prompt = "Work on It"
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}
