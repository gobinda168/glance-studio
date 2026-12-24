import AppKit
import GlanceCore
import SwiftUI

/// What a worktree is and what it takes, with Delete when it can go; the question shows in its place.
struct BranchLine: View {
    let row: BranchRow
    @ObservedObject private var model = BoardModel.shared
    @ObservedObject private var sizes = WorktreeSizes.shared
    @ObservedObject private var cleanup = BranchCleanup.shared

    var body: some View {
        if model.asksInPeek {
            DeleteQuestion(rows: model.asking)
        } else {
            HStack(spacing: 10) {
                StudioIcon(.branch, size: 13).foregroundStyle(StudioColors.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.branch ?? "No branch").font(.studioMono(12)).foregroundStyle(StudioColors.ink).lineLimit(1).truncationMode(.middle)
                    Text(words).font(.studio(12)).foregroundStyle(StudioColors.muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if row.safe {
                    StudioButton(title: "Delete", style: .quiet, busy: cleanup.isRunning, height: 26) { model.asking = [row] }
                }
            }
            .help(row.path)
        }
    }

    private var words: String {
        let line = switch row.line { case .merged: "Merged"; case .nothingNew: "Nothing new yet"; case .unmerged: "Not merged" }
        return [line, row.changed > 0 ? "\(row.changed) uncommitted" : nil, row.safe ? sizes.text(row) : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// What a session left running: its agents, and its servers with Show and Stop.
struct PeekRunning: View {
    let agents: [RunningAgent]
    let servers: [LocalServer]
    @ObservedObject private var watch = CommandWatch.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(agents) { agent in
                HStack(spacing: 10) {
                    Circle().fill(StudioColors.tealInk).frame(width: 6, height: 6).frame(width: 13)
                    Text(agent.title).font(.studio(12.5)).foregroundStyle(StudioColors.ink).lineLimit(1)
                    BoardAgo(prefix: "", date: agent.started).font(.studio(12)).foregroundStyle(StudioColors.muted).fixedSize()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Agent: \(agent.title)")
            }
            ForEach(servers) { server in
                HStack(spacing: 4) {
                    StudioIcon(.globe, size: 13).foregroundStyle(StudioColors.muted).padding(.trailing, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("localhost:\(String(server.port))").font(.studioMono(12)).foregroundStyle(StudioColors.ink)
                        if watch.stuck.contains(server) {
                            Text("Still running after Stop").font(.studio(12)).foregroundStyle(StudioColors.danger)
                        } else {
                            Text(server.name).font(.studio(12)).foregroundStyle(StudioColors.muted)
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    StudioButton(title: "Show", style: .quiet, height: 26) { ServerPage.show(server) }.help("Floats its page here")
                    StudioButton(title: "Stop", style: .quiet, busy: watch.stopping.contains(server), height: 26) { watch.stop(server) }.help("Asks it to quit")
                }
                .help(server.folder)
            }
        }
    }
}

/// A worktree none of the board's sessions is in, beside the Map.
struct BranchPeekView: View {
    let row: BranchRow
    let window: NSWindow?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 2) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.title).font(.studio(15, .semibold)).foregroundStyle(StudioColors.ink).lineLimit(3)
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 7) {
                        Text(row.words).foregroundStyle(row.ink)
                        if let active = row.active { BoardAgo(prefix: "", date: active).foregroundStyle(StudioColors.muted) }
                    }
                    .font(.studio(12, .medium)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                BoardCardAction(icon: .close, title: "Close (Esc)", revealed: true) {
                    BoardModel.shared.show(peek: nil)
                    window?.makeFirstResponder(nil)
                }
            }
            .padding(.leading, 20).padding(.trailing, 12).padding(.top, 16).padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 14) {
                if !row.servers.isEmpty { PeekRunning(agents: [], servers: row.servers) }
                BranchLine(row: row)
            }
            .padding(.horizontal, 20).padding(.top, 8)
            Spacer(minLength: 0)
            if row.changed > 0 {
                HStack {
                    Spacer(minLength: 0)
                    StudioButton(title: "Show changes", height: 32) { WorktreeTabController.open(path: row.path, from: window) }.help("Leaves Command")
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .overlay(alignment: .top) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
            }
        }
        .background(StudioColors.bar)
        .overlay(alignment: .leading) { Rectangle().fill(StudioColors.line).frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.title)
    }
}
