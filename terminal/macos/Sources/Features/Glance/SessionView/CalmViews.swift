import GlanceCore
import GlanceKit
import SwiftUI

// The calm page's own parts (spec 2026-12-24-calm-hyperviz-design.md §A). Replica: design-system/glance/prototype/calm.css.

/// What was done between the question and the answer, in one line that opens to every step. While Claude works: what it does now.
struct CalmStepsLine: View {
    let steps: CalmTurns.Steps
    /// Claude is on this turn.
    var live: SessionLive?
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(steps.open ? 90 : 0))
                if let live { CalmNow(live: live) } else { Text(steps.words).font(.studio(13)).lineLimit(1) }
            }
            .foregroundStyle(hovering ? StudioColors.ink : StudioColors.muted)
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(live == nil ? steps.open ? "Hide the steps" : "Show every step" : steps.words)
        .accessibilityValue(steps.open ? "expanded" : "collapsed")
        .padding(.leading, -8).padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Running npm test 0:12", or "Thinking".
private struct CalmNow: View {
    let live: SessionLive

    var body: some View {
        if let tool = live.tool {
            Text(tool.detail.isEmpty ? tool.name : tool.detail).font(.studio(13)).lineLimit(1).truncationMode(.tail)
            TimelineSpinner()
            if let since = tool.since {
                SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(elapsed(since: since, now: context.date)).font(.studioMono(11.5)).monospacedDigit()
                }
            }
        } else {
            Text("Thinking").font(.studio(13))
            PulseDot()
        }
    }
}

/// "2 earlier questions".
struct CalmEarlierButton: View {
    let count: Int
    let show: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: show) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold))
                Text("\(count) earlier \(count == 1 ? "question" : "questions")").font(.studio(12))
            }
            .foregroundStyle(hovering ? StudioColors.ink : StudioColors.muted)
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? StudioColors.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .frame(maxWidth: .infinity)
    }
}

/// Code, Test, PR, Merge as the peek shows it, from this session's own proof.
struct CalmProgress: View {
    let steps: [Peek.Step]

    var body: some View {
        if !steps.isEmpty {
            PeekSteps(steps: steps).frame(maxWidth: 460).padding(.leading, -34).padding(.vertical, 20)
        }
    }
}

/// The pictures Glance recorded in the newest turn.
struct CalmPictures: View {
    let pictures: [ProofCapture]
    let session: String

    var body: some View {
        if !pictures.isEmpty {
            HStack(alignment: .top, spacing: 14) {
                ForEach(pictures) { capture in
                    Button { QuickLookPreview.shared.show(WorkStore().mediaFolder(session: session).appendingPathComponent(capture.file).path) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            BoardThumbnail(session: session, capture: capture, size: CGSize(width: 340, height: 212))
                            if !capture.caption.isEmpty { Text(capture.caption).font(.studio(12)).foregroundStyle(StudioColors.muted).lineLimit(2) }
                        }
                        .frame(width: 340, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(capture.caption)
                    .accessibilityLabel(capture.caption.isEmpty ? "Screenshot" : capture.caption)
                }
            }
            .padding(.vertical, 12)
        }
    }
}
