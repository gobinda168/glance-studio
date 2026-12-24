import Foundation
import GlanceCore

/// Deletes the worktrees the user confirmed, one after another, each read again just before.
@MainActor
final class BranchCleanup: ObservableObject {
    static let shared = BranchCleanup()
    @Published private(set) var isRunning = false

    func delete(_ rows: [BranchRow]) {
        guard !isRunning, !rows.isEmpty else { return }
        let model = BoardModel.shared
        isRunning = true
        model.asking = []
        Task {
            var gone: [BranchRow] = [], kept: [String] = []
            for row in rows {
                // The board knows sessions the ledger doesn't: another terminal's, the Claude app's.
                if BranchMap.isInUse(row.path, sessions: model.tasks.flatMap(\.sessions), app: Bundle.main.bundlePath) {
                    kept.append("Kept \(Self.name(row)): something is running in it.")
                    continue
                }
                let failure = await Task.detached(priority: .userInitiated) { WorktreeBook.removeMerged(row.path, repo: row.repo) }.value
                if failure.map(\.folderIsGone) ?? true { gone.append(row) }
                if let failure { kept.append(failure.line(Self.name(row))) }
            }
            let size = WorktreeSizes.shared.total(gone).map { ", \($0) back" } ?? ""
            if !gone.isEmpty { model.toast = BoardToast(text: "Deleted \(gone.count) \(gone.count == 1 ? "folder" : "folders")\(size)") }
            if !kept.isEmpty { model.notice = kept.count > 2 ? kept.prefix(2).joined(separator: " ") + " And \(kept.count - 2) more." : kept.joined(separator: " ") }
            isRunning = false
            WorktreesModel.shared.refresh()
        }
    }

    private static func name(_ row: BranchRow) -> String { row.branch ?? URL(fileURLWithPath: row.path).lastPathComponent }
}
