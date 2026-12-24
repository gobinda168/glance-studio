import AppKit
import GlanceCore
import SwiftUI

/// The Map (spec 2026-12-24-command-peek-design.md §2; the replica's `map()`): every worktree, project by project, and what is
/// safe to delete.
struct BranchMapView: View {
    @ObservedObject var model: BoardModel
    let window: NSWindow?
    let width: CGFloat

    var body: some View {
        let rows = model.shownBranches
        let columns = BranchColumns(agents: rows.contains { !$0.agents.isEmpty }, servers: rows.contains { !$0.servers.isEmpty }, note: width >= 700)
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty {
                        Text(model.tasksReady ? "Branches show here once Claude works in a project" : " ")
                            .font(.studio(12)).foregroundStyle(StudioColors.muted)
                            .frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                    ForEach(repos(rows), id: \.self) { repo in
                        let mine = rows.filter { $0.repo == repo }
                        BranchProjectHeader(rows: mine, asking: model.asking, asksHere: !model.asksInPeek).padding(.top, repo == rows.first?.repo ? 0 : 12)
                        ForEach(mine) { row in
                            BranchRowView(row: row, isLast: row.id == mine.last?.id, selected: model.branchSelection == row.path, columns: columns, window: window)
                                .id(row.path)
                        }
                    }
                }
                .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 24)
            }
            .onChange(of: model.branchSelection) { _, path in if let path { proxy.scrollTo(path) } }
            .onAppear { if let path = model.branchSelection { proxy.scrollTo(path) } }
        }
        .frame(width: width)
    }

    /// In the order of the rows.
    private func repos(_ rows: [BranchRow]) -> [String] {
        rows.reduce(into: []) { if $0.last != $1.repo { $0.append($1.repo) } }
    }
}

/// The columns with anything in them.
private struct BranchColumns {
    let agents: Bool
    let servers: Bool
    let note: Bool
}

private struct BranchProjectHeader: View {
    let rows: [BranchRow]
    let asking: [BranchRow]
    let asksHere: Bool
    @ObservedObject private var cleanup = BranchCleanup.shared

    var body: some View {
        let safe = rows.filter(\.safe), asked = asking.filter { $0.repo == rows.first?.repo }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(rows.first?.project ?? "").font(.studio(13.5, .semibold)).foregroundStyle(StudioColors.ink).lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !safe.isEmpty {
                    StudioButton(title: "Delete \(safe.count) merged", icon: .trash, style: .quiet, busy: cleanup.isRunning) {
                        BoardModel.shared.asking = asked.isEmpty ? safe : []
                    }
                }
            }
            .frame(height: 40)
            if asksHere, !asked.isEmpty { DeleteQuestion(rows: asked).padding(.bottom, 8) }
        }
    }
}

private struct BranchRowView: View {
    let row: BranchRow
    let isLast: Bool
    let selected: Bool
    let columns: BranchColumns
    let window: NSWindow?
    @ObservedObject private var sizes = WorktreeSizes.shared
    @State private var hovering = false

    var body: some View {
        Button { BoardModel.shared.show(branch: row) } label: {
            HStack(spacing: 8) {
                BranchDrawing(row: row, isLast: isLast)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.studio(13, .medium)).foregroundStyle(row.safe ? StudioColors.body : StudioColors.ink)
                    Text(row.branch ?? "No branch").font(.studioMono(11)).foregroundStyle(StudioColors.muted)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.words).font(.studio(12)).foregroundStyle(row.ink).lineLimit(1).frame(width: 132, alignment: .leading)
                if columns.agents {
                    Text(agents).font(.studio(12)).foregroundStyle(StudioColors.tealInk).lineLimit(1).frame(width: 64, alignment: .leading)
                        .help(row.agents.map(\.title).joined(separator: "\n"))
                }
                if columns.servers {
                    Text(ports).font(.studioMono(11)).foregroundStyle(StudioColors.body).lineLimit(1).frame(width: 84, alignment: .leading)
                        .help(row.servers.map { "\($0.name) :\($0.port)" }.joined(separator: "\n"))
                }
                if columns.note {
                    Text(note).font(.studioMono(11)).foregroundStyle(StudioColors.muted).lineLimit(1).frame(width: 100, alignment: .trailing)
                }
            }
            .padding(.trailing, 12)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? StudioColors.selection : hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Show changes") { WorktreeTabController.open(path: row.path, from: window) }
            if row.safe { Button("Delete…") { BoardModel.shared.asking = [row] } }
        }
        .help(row.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([row.title, row.branch ?? "no branch", row.words, agents, row.servers.isEmpty ? "" : "servers " + ports, note].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var agents: String { row.agents.isEmpty ? "" : "\(row.agents.count) \(row.agents.count == 1 ? "agent" : "agents")" }
    private var ports: String { row.servers.map { ":\($0.port)" }.joined(separator: " ") }

    private var note: String {
        if case .uncommitted = row.state { return "" }
        return row.changed > 0 ? "\(row.changed) uncommitted" : row.safe ? sizes.text(row) ?? "" : ""
    }
}

/// A branch leaves main and ends in its state; a merged one comes back to it. Main runs down the left.
private struct BranchDrawing: View {
    let row: BranchRow
    let isLast: Bool

    var body: some View {
        Canvas { context, _ in
            func stroke(_ color: Color, _ draw: (inout Path) -> Void) {
                var path = Path()
                draw(&path)
                context.stroke(path, with: .color(color), lineWidth: 1.5)
            }
            func dot(_ x: CGFloat) { context.fill(Path(ellipseIn: CGRect(x: x - 4, y: 20, width: 8, height: 8)), with: .color(row.isMain ? StudioColors.ink : row.ink)) }
            stroke(StudioColors.line3) { $0.move(to: CGPoint(x: 12, y: 0)); $0.addLine(to: CGPoint(x: 12, y: isLast && row.isMain ? 24 : 48)) }
            guard !row.isMain else {
                dot(12)
                return
            }
            stroke(row.ink) {
                $0.move(to: CGPoint(x: 12, y: 46))
                $0.addCurve(to: CGPoint(x: 34, y: 24), control1: CGPoint(x: 12, y: 34), control2: CGPoint(x: 34, y: 38))
                if row.line == .merged { $0.addCurve(to: CGPoint(x: 12, y: 2), control1: CGPoint(x: 34, y: 10), control2: CGPoint(x: 12, y: 14)) }
            }
            dot(34)
        }
        .frame(width: 48, height: 48)
        .accessibilityHidden(true)
    }
}

/// Asks before anything goes, and names all of it. No key presses Delete.
struct DeleteQuestion: View {
    let rows: [BranchRow]
    @ObservedObject private var sizes = WorktreeSizes.shared

    var body: some View {
        let one = rows.count == 1
        VStack(alignment: .leading, spacing: 10) {
            Text("Delete \(one ? rows[0].branch ?? rows[0].title : "\(rows.count) merged worktrees")?").font(.studio(13, .semibold)).foregroundStyle(StudioColors.ink)
            if !one {
                Text(rows.map { URL(fileURLWithPath: $0.path).lastPathComponent }.joined(separator: "\n")).font(.studioMono(11.5)).foregroundStyle(StudioColors.body)
            }
            Text(one ? "Its folder and local branch go, with ignored files such as .env. This can't be undone."
                : "Their folders and local branches go, with ignored files such as .env. This can't be undone.")
                .font(.studio(12.5)).foregroundStyle(StudioColors.body)
            HStack(spacing: 6) {
                StudioButton(title: "Delete" + (sizes.total(rows).map { " \($0)" } ?? ""), style: .primary) { BranchCleanup.shared.delete(rows) }
                StudioButton(title: "Cancel", style: .quiet) { BoardModel.shared.asking = [] }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.solid))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(StudioColors.line3, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

extension BranchRow {
    var words: String {
        switch state {
        case .session(_, let why): why
        case .uncommitted(let count): "\(count) uncommitted"
        case .nothingNew: isMain ? "Main" : "Nothing new yet"
        case .served: "Merged, server on"
        case .merged: "Merged"
        case .unmerged: isMain ? "Main" : "Not merged"
        }
    }
    var ink: Color {
        switch state {
        case .session(let lane, _): TaskDot.ink(lane, failing: false)
        case .merged, .served: StudioColors.syntaxType
        case .uncommitted, .nothingNew, .unmerged: StudioColors.body
        }
    }
}
