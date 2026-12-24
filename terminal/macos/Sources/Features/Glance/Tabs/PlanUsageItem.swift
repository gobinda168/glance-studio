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
/// from 90%, rolling to new values. The tooltip has both windows. Hidden without data.
struct PlanUsageItem: View {
    @ObservedObject private var model = PlanUsageModel.shared
    @ObservedObject private var features = StudioFeatures.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    Button { UsageTabController.open(from: NSApp.keyWindow) } label: { numbers }
                        .buttonStyle(ChromeButtonStyle())
                        .help(summary + "\nClick for token usage by day, week and month.")
                        .accessibilityHint("Opens Usage")
                } else {
                    numbers.help(summary)
                }
            }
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
