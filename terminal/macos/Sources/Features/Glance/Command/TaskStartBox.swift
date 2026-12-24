import GlanceCore
import GlanceKit
import SwiftUI

/// Start (the replica's `.tk-start`): the task's text as the first message, its project, and whether it gets a worktree of
/// its own. Nothing reaches Claude before Start is pressed; what's typed is kept until the session has begun.
struct TaskStartBox: View {
    let card: TaskCard
    let todo: Captures.Todo
    let window: NSWindow?
    @ObservedObject private var model = BoardModel.shared
    @State private var text: String
    @State private var project: String?
    @State private var worktree: Bool
    @State private var problem: String?
    @FocusState private var focused: Bool
    private let projects: [String]

    init(card: TaskCard, todo: Captures.Todo, window: NSWindow?) {
        self.card = card
        self.todo = todo
        self.window = window
        let projects = TaskActions.projects()
        self.projects = projects
        let kept = TaskSessions.shared.drafts[todo.id]
        // A second session on a task starts from nothing: the first already had the task's text.
        _text = State(initialValue: kept ?? (card.sessions.isEmpty ? Self.message(todo) : ""))
        _project = State(initialValue: card.project ?? projects.first { TaskBoard.name(ofProject: $0) == card.projectName })
        // Two tickets in one project would otherwise change the same files.
        _worktree = State(initialValue: TaskStore.shared.info(todo.id).ticket != nil)
        _problem = State(initialValue: kept == nil ? nil : "Not started yet. Your message is kept.")
    }

    /// The notes when they hold the whole of the text already (it was pasted), else the title with them.
    private static func message(_ todo: Captures.Todo) -> String {
        let notes = todo.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes.isEmpty { return todo.text }
        return notes.hasPrefix(todo.text.trimmingCharacters(in: ["…"])) ? notes : todo.text + "\n\n" + notes
    }

    private var ready: Bool { project != nil && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(todo.text)
                .font(.studio(14, .semibold))
                .foregroundStyle(StudioColors.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                label("First message to Claude")
                TextEditor(text: $text)
                    .font(.studio(13))
                    .foregroundStyle(StudioColors.ink)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(6)
                    .frame(height: 104)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioColors.field))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(focused ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
                    .accessibilityLabel("First message to Claude")
            }
            VStack(alignment: .leading, spacing: 6) {
                label("Project")
                if projects.isEmpty {
                    Text("Open a terminal in a git repository first.")
                        .font(.studio(12)).foregroundStyle(StudioColors.muted)
                } else {
                    Picker("Project", selection: $project) {
                        if project == nil { Text("Pick a project").tag(String?.none) }
                        ForEach(projects, id: \.self) { path in
                            Text(TaskBoard.name(ofProject: path)).tag(String?.some(path))
                        }
                    }
                    .labelsHidden()
                    .help(project.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "")
                }
            }
            Toggle(isOn: $worktree) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("New worktree").font(.studio(12.5, .medium)).foregroundStyle(StudioColors.ink)
                    Text("Keeps its changes apart from your other tasks").font(.studio(11.5)).foregroundStyle(StudioColors.muted)
                }
            }
            .toggleStyle(.checkbox)
            if let problem {
                Text(problem)
                    .font(.studio(12, .medium)).foregroundStyle(StudioColors.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                StudioButton(title: "Details", style: .quiet) { TaskActions.details(todo, from: window) }
                Spacer(minLength: 0)
                if todo.status == .todo {
                    StudioButton(title: "I'll do it") {
                        CaptureStore.shared.setStatus(todo.id, .doing)
                        BoardModel.shared.starting = nil
                    }
                    .help("Moves it to Working, without Claude")
                }
                StudioButton(title: "Start Claude", hint: "⌘↩", style: .primary, busy: model.creating.contains(todo.id), enabled: ready, action: start)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(project == nil ? "Pick a project first" : "")
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(StudioColors.solid)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: text) { TaskSessions.shared.drafts[todo.id] = text == Self.message(todo) ? nil : text }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.studio(11.5, .semibold)).foregroundStyle(StudioColors.muted)
    }

    private func start() {
        guard ready, let project, !model.creating.contains(todo.id) else { return }
        let message: String
        switch TaskStart.message(text) {
        case .success(let made): message = made
        case .failure(let refusal):
            problem = refusal.message
            return
        }
        TaskSessions.shared.drafts[todo.id] = text
        TaskStore.shared.setProject(project, for: todo.id)
        let (task, window) = (todo.id, window)
        let open: (String) -> Bool = { folder in
            let opened = TaskSessions.shared.start(task: task, message: message, folder: folder, beside: window)
            if opened {
                BoardModel.shared.starting = nil
                if let ticket = TaskStore.shared.info(task).ticket { TicketService.shared.noteWorkOn(ticket, folder: project) }
            }
            return opened
        }
        if worktree {
            model.creating.insert(task)
            NewWorktreeFlow.create(in: project, task: todo.text, ended: { BoardModel.shared.creating.remove(task) }, open: open)
        } else if !open(project) {
            problem = "Couldn't open a tab there. Is the folder still at \((project as NSString).abbreviatingWithTildeInPath)?"
        }
    }
}
