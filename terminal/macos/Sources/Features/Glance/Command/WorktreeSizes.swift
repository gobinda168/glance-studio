import Foundation
import GlanceCore

/// What the folders that can go take on disk, one at a time, only while Command is on screen. Kept until a session was in
/// the folder again.
@MainActor
final class WorktreeSizes: ObservableObject {
    static let shared = WorktreeSizes()
    @Published private(set) var bytes: [String: Int64] = [:]
    private var measured: [String: Date] = [:]
    private var wanted: [BranchRow] = []
    private var run: Task<Void, Never>?

    func want(_ rows: [BranchRow]) {
        wanted = rows
        guard run == nil, !rows.isEmpty else { return }
        run = Task { [weak self] in
            // An empty `wanted` ends it.
            while let row = self?.next() {
                let size = await Task.detached(priority: .background) { Self.size(row.path) }.value
                guard let self else { return }
                self.bytes[row.path] = size
                self.measured[row.path] = row.active ?? .distantPast
            }
            self?.run = nil
        }
    }

    private func next() -> BranchRow? { wanted.first { measured[$0.path] != $0.active ?? .distantPast } }

    /// Nil until every one is known: part of a total would be a wrong one.
    func total(_ rows: [BranchRow]) -> String? {
        let known = rows.compactMap { bytes[$0.path] }
        return !rows.isEmpty && known.count == rows.count ? ByteCountFormatter.string(fromByteCount: known.reduce(0, +), countStyle: .file) : nil
    }

    func text(_ row: BranchRow) -> String? { total([row]) }

    nonisolated private static func size(_ path: String) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        guard let files = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        // A build folder has hundreds of thousands of files: a pool each, or their URLs pile up until the end.
        while autoreleasepool(invoking: {
            guard let file = files.nextObject() as? URL else { return false }
            total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
            return true
        }) {}
        return total
    }
}
