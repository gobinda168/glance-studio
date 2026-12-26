import GlanceCore
import GlanceKit
import SwiftUI

// The calm page's own parts (spec 2026-12-24-calm-hyperviz-design.md §A). Replica: design-system/glance/prototype/calm.css.

/// One line for a whole turn, one height from its first second: what Claude does or did (it opens to every step), how far the
/// code is, how long it took.
struct WorkLine: View {
    let work: CalmTurns.Work
    /// Said in place of the running tool: "Writing the answer", "Waiting for you".
    var now: String?
    let toggle: () -> Void
    @State private var hovering = false
    @State private var shown: String?

    private var wanted: String { work.live ? now ?? work.words : work.words }
    private var words: String { work.live ? shown ?? wanted : wanted }
    private var canOpen: Bool { !work.blocks.isEmpty }
    /// One thing turns at a time.
    private var turning: Bool { work.live && !hovering && !work.stages.contains { $0.state == .now } }

    var body: some View {
        // The ideal width is where the marks have room for their names.
        ViewThatFits(in: .horizontal) {
            line(wide: true).frame(minWidth: 0, idealWidth: 620, maxWidth: .infinity)
            line(wide: false)
        }
        .frame(height: 28)
        .padding(.bottom, 20)
        .task(id: wanted) {
            // Many tools are done in no time: their words stay long enough to be read.
            if work.live, now == nil, wanted == "Thinking", shown != nil { try? await Task.sleep(for: .seconds(0.8)) }
            if !Task.isCancelled { shown = wanted }
        }
    }

    private func line(wide: Bool) -> some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    ZStack {
                        if turning {
                            TimelineSpinner()
                        } else if canOpen {
                            StudioIcon(.chevronRight, size: 11, weight: 2).rotationEffect(.degrees(work.open ? 90 : 0))
                                .foregroundStyle(StudioColors.muted)
                        }
                    }
                    .frame(width: 12, height: 12)
                    Text(words).font(.studio(13)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(hovering && canOpen ? StudioColors.ink : work.live ? StudioColors.body : StudioColors.muted)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering && canOpen ? StudioColors.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canOpen)
            .onHover { hovering = $0 }
            .help(!canOpen ? "" : work.open ? "Hide the steps" : "Show every step")
            .accessibilityValue(!canOpen ? "" : work.open ? "expanded" : "collapsed")
            .padding(.leading, -8)
            ZStack {
                if !work.stages.isEmpty { StageMarks(steps: work.stages, wide: wide).padding(.leading, 16).transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.16), value: work.stages.isEmpty)
            time.font(.studioMono(11.5)).monospacedDigit().foregroundStyle(StudioColors.muted)
                .lineLimit(1).fixedSize().frame(minWidth: 44, alignment: .trailing)
        }
    }

    @ViewBuilder private var time: some View {
        if let started = work.started {
            if work.live {
                SwiftUI.TimelineView(.periodic(from: started, by: 1)) { Text(playTime($0.date.timeIntervalSince(started))) }
            } else if let ended = work.ended {
                Text(playTime(ended.timeIntervalSince(started)))
            }
        } else {
            Text("")
        }
    }
}

/// "1:07".
func playTime(_ seconds: TimeInterval) -> String {
    let whole = max(0, Int(seconds))
    return String(format: "%d:%02d", whole / 60, whole % 60)
}

/// Code, Test, PR, Merge, each at the place it keeps for the whole turn.
private struct StageMarks: View {
    let steps: [Peek.Step]
    let wide: Bool

    private static let columns: [CGFloat] = [118, 116, 100]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let isLast = index == steps.count - 1
                HStack(spacing: 5) {
                    StageMark(state: step.state)
                    if wide {
                        Text(step.name).font(.studio(12, .medium)).foregroundStyle(ink(step.state)).fixedSize()
                        if !step.note.isEmpty {
                            Text(step.note).font(.studio(12)).foregroundStyle(step.state == .bad ? StudioColors.danger : StudioColors.muted).fixedSize()
                        }
                    }
                    if !isLast {
                        ZStack(alignment: .leading) {
                            Capsule().fill(StudioColors.line3)
                            Capsule().fill(StudioColors.ok).scaleEffect(x: step.state == .done ? 1 : 0, anchor: .leading)
                        }
                        .frame(minWidth: 4, maxWidth: .infinity).frame(height: 1.5)
                        .padding(.leading, wide ? 1 : 0).padding(.trailing, wide ? 6 : 5)
                    }
                }
                .frame(width: isLast ? nil : wide ? Self.columns[min(index, 2)] : 30, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([step.name + ": " + spoken(step.state), step.note].filter { !$0.isEmpty }.joined(separator: ", "))
            }
        }
        .modifier(Eased(value: steps.map(\.state)))
    }

    private func ink(_ state: Peek.Step.State) -> Color {
        switch state {
        case .none: StudioColors.muted
        case .now: StudioColors.tealInk
        case .done, .yours: StudioColors.body
        case .bad: StudioColors.danger
        }
    }

    private func spoken(_ state: Peek.Step.State) -> String {
        switch state {
        case .none: "not yet"
        case .now: "in progress"
        case .done, .yours: "done"
        case .bad: "failed"
        }
    }
}

private struct StageMark: View {
    let state: Peek.Step.State
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let closed = state == .done || state == .bad
        ZStack {
            Circle().strokeBorder(state == .now ? StudioColors.tealInk.opacity(0.25) : closed ? .clear : StudioColors.line3, lineWidth: 1.5)
            if closed { Circle().fill(state == .done ? StudioColors.ok : StudioColors.danger) }
            if state == .now {
                Looping(loop: .turn, period: 0.9) {
                    Circle().inset(by: 0.75).trim(from: 0, to: reduceMotion ? 1 : 0.25)
                        .stroke(StudioColors.tealInk, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .frame(width: 14, height: 14)
                }
            }
            StudioIcon(state == .bad ? .close : .check, size: 9, weight: 3.4).foregroundStyle(StudioColors.bar)
                .scaleEffect(closed ? 1 : 0.4).opacity(closed ? 1 : 0)
        }
        .frame(width: 14, height: 14)
    }
}

/// Eases a change of `value`, unless the user wants less motion.
private struct Eased<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: value)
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
            .padding(.top, 24)
        }
    }
}
