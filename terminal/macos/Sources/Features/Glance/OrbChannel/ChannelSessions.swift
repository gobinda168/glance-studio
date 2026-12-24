import AppKit
import Darwin
import GlanceCore

/// Which Studio split a `claude` runs in (spec "Parts", "Session → tab"): the split whose foreground process group is
/// the `claude`'s group. And whether that `claude` was started with the channel flag.
@MainActor
enum ChannelSessions {
    /// The terminal a `claude` runs in, on screen or not.
    static func terminal(claudePID: Int32) -> Ghostty.SurfaceView? {
        let group = getpgid(claudePID)
        guard group > 0 else { return nil }
        return TerminalController.all.lazy.flatMap(\.surfaceTree).first { $0.surfaceModel?.foregroundPID == Int(group) }
    }

    static func resolve(claudePID: Int32) -> (surface: String?, channel: Bool) {
        let arguments = ProcessArguments.read(pid: Int(claudePID))?.arguments ?? []
        return (terminal(claudePID: claudePID)?.id.uuidString, ChannelLaunch.hasChannel(arguments: arguments))
    }
}
