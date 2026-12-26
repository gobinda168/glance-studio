import CoreGraphics
import Foundation

/// What the dragon does when nobody asks (the prototype's `LIFE`): over whatever its face says, without a sound, and always back on its own spot.
public enum PetHabit: String, CaseIterable, Sendable {
  case ruffle, swish, peer, knead, stretch, yawn, hover

  public var seconds: Double {
    switch self {
    case .ruffle: 1.5
    case .swish: 2.8
    case .peer: 3.2
    case .knead: 2.6
    case .stretch: 4.4
    case .yawn: 3.6
    case .hover: 4.6
    }
  }

  /// How often it picks this one beside the others, and the seconds before it does again.
  var share: (every: Double, rest: Double) {
    switch self {
    case .ruffle: (4, 8)
    case .swish: (4, 6)
    case .peer: (3, 10)
    case .knead: (3, 12)
    case .stretch: (2, 25)
    case .yawn: (1, 35)
    case .hover: (1, 50)
    }
  }

  /// How far up in the air it is.
  func air(at p: Double) -> Double { self == .hover ? held(p, 0.09, 0.32, 0.68, 0.92) : 0 }

  /// How it stands `p` of the way through. It starts and ends at rest.
  public func stance(at p: Double) -> PetStance {
    switch self {
    case .ruffle, .swish, .peer: return PetStance()
    case .knead: return PetStance(x: 1.5 * sin(p * 4 * .pi) * hump(p))
    case .stretch:
      let k = held(p, 0.02, 0.26, 0.5, 0.72)
      return PetStance(scale: CGSize(width: 1 + 0.035 * k, height: 1 - 0.09 * k))
    case .yawn: return PetStance(scale: CGSize(width: 1, height: 1 + 0.035 * held(p, 0.05, 0.34, 0.6, 0.8)))
    case .hover:
      let air = air(at: p), round = 2 * .pi * ease(part(p, 0.2, 0.82)), crouch = hump(part(p, 0, 0.13)) + hump(part(p, 0.88, 1))
      return PetStance(x: 30 * sin(round) * air, y: air * (62 + 12 * (1 - cos(round)) + 4 * sin(Self.beat(p) - 1.2)), tilt: 9 * cos(round) * sin(.pi * p) * air,
                       scale: CGSize(width: 1 + 0.045 * crouch, height: 1 - 0.11 * crouch))
    }
  }

  /// Nine wingbeats.
  static func beat(_ p: Double) -> Double { 2 * .pi * p * 9 }
}

/// Up from `a` to `b`, down again from `c` to `d`.
private func held(_ p: Double, _ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double { ease(part(p, a, b)) - ease(part(p, c, d)) }

extension PetDragonPose {
  mutating func follow(_ habit: PetHabit, _ p: Double) {
    let arc = hump(p)
    switch habit {
    case .ruffle:
      let k = held(p, 0, 0.3, 0.62, 1)
      wings += (0.46 - wings) * k
      flap += 13 * sin(p * 10 * .pi) * k
      twist += 0.1 * sin(p * 6 * .pi) * arc
    case .swish:
      tail += 0.52 * sin(p * 3 * .pi) * arc
      coil = 0.5 * hump(part(p, 0.1, 0.7))
      twist -= 0.16 * sin(p * 3 * .pi - 0.5) * arc
    case .peer:
      let left = held(p, 0.03, 0.2, 0.4, 0.55), right = held(p, 0.4, 0.58, 0.8, 0.98)
      twist += 0.62 * (left - right)
      nod += 7 * (left + right)
      lid *= 1 + 0.12 * (left + right)
      tail += 0.09 * (right - left)
    case .knead:
      knead = held(p, 0, 0.16, 0.84, 1)
      step = p * 3
      nod -= 6 * arc
      tail += 0.1 * sin(p * 4 * .pi) * arc
    case .stretch:
      let k = held(p, 0.04, 0.34, 0.62, 0.9), beats = part(p, 0.4, 0.74)
      wings += (1 - wings) * k
      flap += 15 * sin(5 * .pi * beats) * hump(beats)
      lift -= 0.3 * held(p, 0.02, 0.26, 0.42, 0.62)
      nod += 15 * held(p, 0.3, 0.5, 0.66, 0.88)
      coil = 0.45 * k
    case .yawn:
      let k = held(p, 0.05, 0.36, 0.6, 0.78), shake = part(p, 0.78, 1)
      jaw = max(jaw, 31 * k)
      nod += 21 * k
      lid *= 1 - 0.97 * held(p, 0.03, 0.26, 0.68, 0.84)
      wings += (0.42 - wings) * k
      flap += 2 * sin(p * 40 * .pi) * k
      twist += 0.2 * sin(shake * 5 * .pi) * hump(shake)
      coil = 0.3 * k
    case .hover:
      let air = habit.air(at: p)
      wings += (0.9 - wings) * held(p, 0, 0.14, 0.86, 1)
      flap = air * (30 * cos(PetHabit.beat(p) - 1) - 3)
      fly = 0.62 * air
    }
  }
}

/// What it does next: never the same twice in a row, and the big ones seldom.
public struct PetHabits: Sendable {
  private var last: PetHabit?
  private var began: [PetHabit: TimeInterval] = [:]

  public init() {}

  /// `luck` 0..<1 picks. Nil when all of them were just done.
  public mutating func next(at now: TimeInterval, luck: Double) -> PetHabit? {
    let able = PetHabit.allCases.filter { habit in habit != last && began[habit].map { now - $0 > habit.share.rest } ?? true }
    var left = luck * able.reduce(0) { $0 + $1.share.every }
    guard let next = able.first(where: { left -= $0.share.every; return left < 0 }) else { return nil }
    did(next, at: now)
    return next
  }

  public mutating func did(_ habit: PetHabit, at now: TimeInterval) { (last, began[habit]) = (habit, now) }
}
