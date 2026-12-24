import SwiftUI

/// Apple Intelligence's edge light: its blue, violet, pink and orange turning around the shape. A crisp line with a
/// soft inner glow on the edge, and a blurred bloom behind; the bloom flares as the card arrives. Still under Reduce
/// Motion, and only ticks while on screen.
struct IntelligenceGlow<S: InsettableShape>: View {
  enum Part { case edge, bloom }

  static var colors: [Color] {
    [0xBC82F3, 0xF5B9EA, 0x8D9FFF, 0xFF6778, 0xFFBA71, 0xC686FF, 0xBC82F3].map { GlanceColor.rgb($0) }
  }

  let shape: S
  let live: Bool
  let flare: Bool
  let part: Part

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live)) { context in
      let t = live ? context.date.timeIntervalSinceReferenceDate : 0
      let light = AngularGradient(colors: Self.colors, center: .center,
                                  angle: .degrees(t.truncatingRemainder(dividingBy: 4) / 4 * 360))
      // A slow breath under the turn, so it reads as light rather than a spinning stroke.
      let breath = live ? 0.5 + 0.5 * sin(t * 1.6) : 0.5
      switch part {
      case .edge:
        ZStack {
          shape.strokeBorder(light, lineWidth: 6).blur(radius: 5).opacity(0.55 + 0.15 * breath)
          shape.strokeBorder(light, lineWidth: 1.5)
        }
        .clipShape(shape)
      case .bloom:
        ZStack {
          shape.stroke(light, lineWidth: flare ? 16 : 8).blur(radius: flare ? 22 : 12)
            .opacity(flare ? 0.95 : 0.45 + 0.2 * breath)
          shape.stroke(light, lineWidth: 3).blur(radius: 4).opacity(0.8)
        }
      }
    }
    .allowsHitTesting(false)
  }
}
