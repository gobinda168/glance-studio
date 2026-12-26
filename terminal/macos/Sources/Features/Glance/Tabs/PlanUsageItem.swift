import Combine
import GlanceCore
import SwiftUI

/// Claude's plan usage for the top bar, shared by every window: one watcher of the status-line script's `usage.json`
/// (the same file the Glance pane's usage strip reads).
@MainActor
final class PlanUsageModel: ObservableObject {
    static let shared = PlanUsageModel()

    @Published private(set) var reading: UsageWatcher.Reading?
    private let watcher = UsageWatcher()

    private init() {
        watcher.onChange = { [weak self] reading in MainActor.assumeIsolated { self?.reading = reading } }
        watcher.start()
    }
}

/// "5h 57%", and "week 74%" once the week is high (`PlanUsage.barWindows`): plain numbers in mono, amber from 70%, red
/// from 90%, rolling to new values. Under the pointer a card has both windows. Hidden without data.
struct PlanUsageItem: View {
    @ObservedObject private var model = PlanUsageModel.shared
    @ObservedObject private var features = StudioFeatures.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var card = PlanUsageCard.Popup()

    var body: some View {
        if let reading = model.reading {
            let summary = reading.usage.hoverText(now: Date(), updated: reading.updated)
            let numbers = HStack(spacing: 12) {
                ForEach(reading.usage.barWindows, id: \.label) { number($0.label, $0.window) }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .contentShape(Capsule())
            Group {
                // With Usage on, a click opens it: tokens by day, week and month.
                if features.isOn(.usage) {
                    Button { card.hover(false); UsageTabController.open(from: NSApp.keyWindow) } label: { numbers }
                        .buttonStyle(ChromeButtonStyle())
                        .accessibilityHint("Opens Usage")
                } else {
                    numbers
                }
            }
            .background(PlanUsageCard.Anchor(popup: card))
            .onHover { card.hover($0) }
            .onDisappear { card.hover(false) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            .padding(.trailing, 8) // the numbers stand apart from the controls after them
        } else {
            // The toolbar drops zero-sized items, so keep a sliver.
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private func number(_ label: String, _ window: PlanUsage.Window) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(GlassChrome.ink2)
            Text("\(window.shownPercent)%")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(ink(window.severity))
                .contentTransition(reduceMotion ? .opacity : .numericText(value: window.percent))
        }
        .animation(reduceMotion ? GlassChrome.fade : .smooth(duration: 0.6), value: window.percent)
    }

    private func ink(_ severity: PlanUsage.Window.Severity) -> Color {
        switch severity {
        case .normal: GlassChrome.ink
        case .warn: GlassChrome.warnInk
        case .critical: GlassChrome.criticalInk
        }
    }
}

/// Both limits as bars, when each starts again, and how old the numbers are. Replica: waiting.{js,css}.
struct PlanUsageCard: View {
    static let margin: CGFloat = 24
    static let width: CGFloat = 288
    @ObservedObject private var model = PlanUsageModel.shared
    @ObservedObject private var features = StudioFeatures.shared

    var body: some View {
        if let reading = model.reading {
            let now = Date(), age = PlanUsage.ageText(updated: reading.updated, now: now)
            VStack(alignment: .leading, spacing: 14) {
                if let five = reading.usage.fiveHour { limit("5-hour limit", five, now) }
                if let week = reading.usage.sevenDay { limit("Weekly limit", week, now) }
                VStack(spacing: 9) {
                    Rectangle().fill(StudioColors.line2).frame(height: 1)
                    HStack {
                        Text(age.prefix(1).uppercased() + age.dropFirst())
                        Spacer(minLength: 8)
                        if features.isOn(.usage) { Text("Click for tokens by day") }
                    }
                    .font(.studio(11.5)).foregroundStyle(StudioColors.muted)
                }
            }
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
            .frame(width: Self.width)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(StudioColors.solid))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(StudioColors.line3, lineWidth: 1))
            .shadow(color: .black.opacity(0.26), radius: 14, y: 6)
            .padding(Self.margin)
            .fixedSize()
        }
    }

    private func limit(_ name: String, _ window: PlanUsage.Window, _ now: Date) -> some View {
        let tint: Color? = switch window.severity {
        case .normal: nil
        case .warn: StudioColors.amber
        case .critical: StudioColors.danger
        }
        let time = Date.FormatStyle.dateTime.hour().minute()
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(name).font(.studio(13, .medium)).foregroundStyle(StudioColors.ink)
                Spacer(minLength: 8)
                Text("\(window.shownPercent)% used").font(.studio(13)).monospacedDigit().foregroundStyle(tint ?? StudioColors.ink)
            }
            Capsule().fill(StudioColors.chip).frame(height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(tint ?? StudioColors.body).frame(width: (Self.width - 32) * window.percent / 100)
                }
            HStack {
                Text("Starts again in \(window.shortResetText(now: now))").foregroundStyle(StudioColors.body)
                Spacer(minLength: 8)
                Text(window.resetsAt.formatted(Calendar.current.isDate(window.resetsAt, inSameDayAs: now) ? time : time.weekday(.abbreviated)))
                    .foregroundStyle(StudioColors.muted)
            }
            .font(.studio(12))
        }
    }

    /// Shows the card under the numbers while the pointer rests on them. The panel never takes the keyboard.
    @MainActor
    final class Popup {
        fileprivate weak var anchor: NSView?
        private var popup: ShellPopup?
        private var wait: Task<Void, Never>?

        func hover(_ on: Bool) {
            wait?.cancel()
            guard on else { popup?.close(); popup = nil; return }
            wait = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self, let anchor, let window = anchor.window else { return }
                let content = PlanUsageCard(), size = NSHostingView(rootView: content).fittingSize
                guard size.width > 1 else { return }
                let place = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
                let card = popup ?? ShellPopup(content)
                popup = card
                // Its right edge under the numbers' right edge.
                card.show(over: window, anchor: place, size: size, leading: size.width - PlanUsageCard.margin - place.width, margin: PlanUsageCard.margin)
            }
        }
    }

    struct Anchor: NSViewRepresentable {
        let popup: Popup

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            popup.anchor = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) { popup.anchor = view }
    }
}
