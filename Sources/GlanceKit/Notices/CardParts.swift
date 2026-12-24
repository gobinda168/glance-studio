import GlanceCore
import SwiftUI

/// How the notification card comes and goes, and how old it is.
@MainActor
enum CardMotion {
  static var arrival: Animation {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.38, dampingFraction: 0.82)
  }
  static let exit = Animation.easeIn(duration: 0.16)
  /// MASTER §2's rim: a light top edge fading down the sides, so the glass doesn't read as grey.
  static let rim = LinearGradient(stops: [.init(color: .white.opacity(0.26), location: 0), .init(color: .white.opacity(0.08), location: 0.35),
                                          .init(color: .white.opacity(0.04), location: 1)], startPoint: .top, endPoint: .bottom)

  /// `now`, `4m`, `2h`, then the day.
  static func age(_ date: Date, now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(date))
    if seconds < 60 { return "now" }
    if seconds < 3600 { return "\(Int(seconds / 60))m" }
    if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }
}

/// Glass (MASTER §2, Regular), or the solid surface under Reduce Transparency.
struct CardSurface<S: Shape>: ViewModifier {
  let shape: S
  let solid: Bool

  func body(content: Content) -> some View {
    if solid {
      content.background(shape.fill(GlanceColor.solid))
    } else {
      content.modifier(GlassSurface(shape: shape))
    }
  }
}

/// A card's question or message in full: it grows with the text, then scrolls past `maxHeight`, so a long ask is never
/// cut off with "…". The words can be selected and copied.
struct CardMessage<Content: View>: View {
  var maxHeight: CGFloat = 220
  var spacing: CGFloat = 6
  @ViewBuilder let content: Content
  @State private var height: CGFloat = 0

  var body: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: spacing) { content }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
    }
    .scrollIndicators(height > maxHeight ? .automatic : .never)
    .scrollDisabled(height <= maxHeight)
    .frame(height: min(max(height, 1), maxHeight))
  }
}

/// A glass pill under the cards: what waits behind it, or Clear all.
struct StackChip: View {
  let title: String
  var detail: String?
  var icon: String?
  let label: String
  let action: () -> Void
  @State private var hovering = false

  init(_ title: String, detail: String? = nil, icon: String? = nil, label: String, action: @escaping () -> Void) {
    self.title = title
    self.detail = detail
    self.icon = icon
    self.label = label
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        if let icon {
          Image(systemName: icon).font(.system(size: 8.5, weight: .bold)).accessibilityHidden(true)
        }
        Text(title).font(GlanceFont.sans(12, .medium)).monospacedDigit().fixedSize()
        if let detail { Text("· " + detail).font(GlanceFont.sans(12)).truncationMode(.tail) }
      }
      .lineLimit(1)
      .foregroundStyle(hovering ? GlanceColor.ink : GlanceColor.muted)
      .padding(.horizontal, 12)
      .frame(height: 26)
      .modifier(GlassSurface(shape: Capsule()))
      .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .onHover { hovering = $0 }
    .animation(.easeOut(duration: 0.16), value: hovering)
    .accessibilityLabel(label)
  }
}

/// A small round ✕ that only closes the card: muted until the pointer is on it.
struct DismissButton: View {
  let label: String
  let action: () -> Void
  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      Image(systemName: "xmark")
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(hovering ? GlanceColor.ink : GlanceColor.muted)
        .frame(width: 24, height: 24)
        .background(Circle().fill(Color.primary.opacity(hovering ? 0.10 : 0)))
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .onHover { hovering = $0 }
    .animation(.easeOut(duration: 0.16), value: hovering)
    .accessibilityLabel(label)
  }
}

/// A card arriving or leaving: up a little, a touch smaller, blurred, clear.
struct Rise: ViewModifier {
  let on: Bool
  let offset: CGFloat
  let scale: CGFloat
  let blur: CGFloat

  func body(content: Content) -> some View {
    content
      .offset(y: on ? offset : 0)
      .scaleEffect(on ? scale : 1, anchor: .top)
      .blur(radius: on ? blur : 0)
      .opacity(on ? 0 : 1)
  }
}
