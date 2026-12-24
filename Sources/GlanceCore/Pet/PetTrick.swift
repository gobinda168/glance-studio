import CoreGraphics
import Foundation

/// How the pet stands, on its 120-unit square with y up. At rest: `PetStance()`.
public struct PetStance: Equatable, Sendable {
  public var x = 0.0
  public var y = 0.0
  /// Degrees, clockwise.
  public var tilt = 0.0
  public var scale = CGSize(width: 1, height: 1)
  /// Radians round its own axis, as a ball turns: the face goes round the side.
  public var turn = 0.0
  /// Each ear about its foot, in degrees.
  public var ears = CGSize.zero
  /// Where its paws are (y down, as it's drawn); nil when they're away.
  public var paws: [CGPoint]?

  public init(x: Double = 0, y: Double = 0, tilt: Double = 0, scale: CGSize = CGSize(width: 1, height: 1), turn: Double = 0,
              ears: CGSize = .zero, paws: [CGPoint]? = nil) {
    (self.x, self.y, self.tilt, self.scale, self.turn, self.ears, self.paws) = (x, y, tilt, scale, turn, ears, paws)
  }
}

/// What the pet does. The first six can be asked for; the rest come from play. Signed off in the replica (`petplay.js`).
public enum PetTrick: String, CaseIterable, Sendable {
  case flip, spin, dance, peekaboo, dead, wave
  case dizzy, sulk, love, laugh

  public enum Puff: Sendable { case heart, star, note }

  public static let menu: [PetTrick] = [.flip, .spin, .dance, .peekaboo, .dead, .wave]

  public var name: String {
    switch self {
    case .flip: "Backflip"
    case .spin: "Spin"
    case .dance: "Dance"
    case .peekaboo: "Peekaboo"
    case .dead: "Play Dead"
    case .wave: "Wave"
    case .dizzy, .sulk, .love, .laugh: rawValue
    }
  }

  public var seconds: Double {
    switch self {
    case .flip: 1.15
    case .spin, .laugh: 1.3
    case .dance, .sulk: 3.6
    case .peekaboo, .dizzy: 2.6
    case .dead: 3.2
    case .wave, .love: 1.7
    }
  }

  public var puff: Puff? {
    switch self {
    case .love: .heart
    case .dizzy: .star
    case .dance: .note
    default: nil
    }
  }

  /// Its face `p` of the way through, 0…1.
  public func face(at p: Double) -> PetMood {
    switch self {
    case .flip: p < 0.2 ? .curious : p < 0.8 ? .surprised : .done
    case .spin: p < 0.85 ? .laughing : .done
    case .dance: p > 0.45 && p < 0.7 ? .laughing : .done
    case .peekaboo: p < 0.62 ? .idle : p < 0.76 ? .surprised : .laughing
    case .dead: p < 0.1 ? .surprised : p < 0.78 ? .dead : .laughing
    case .wave: .done
    case .dizzy: .dizzy
    case .sulk: .sulky
    case .love: .love
    case .laugh: .laughing
    }
  }

  /// How it stands `p` of the way through. It starts and ends at rest.
  public func stance(at p: Double) -> PetStance {
    let pi = Double.pi
    switch self {
    case .flip:
      let air = part(p, 0.2, 0.8), down = hump(part(p, 0, 0.2)), land = hump(part(p, 0.8, 1)), up = hump(air)
      return PetStance(y: 74 * up, tilt: -360 * ease(air),
                       scale: CGSize(width: 1 + 0.12 * down + 0.14 * land - 0.05 * up, height: 1 - 0.18 * down - 0.18 * land + 0.07 * up),
                       ears: CGSize(width: -14 * up, height: 14 * up))
    case .spin:
      return PetStance(y: 12 * hump(p), turn: 4 * pi * ease(p), ears: CGSize(width: -16 * hump(p), height: 16 * hump(p)))
    case .dance:
      let beat = sin(p * 8 * pi), k = min(part(p, 0, 0.06), 1 - part(p, 0.94, 1))
      return PetStance(x: 8 * beat * k, y: 9 * abs(beat) * k, tilt: 13 * beat * k, ears: CGSize(width: 10 * beat, height: 10 * beat),
                       paws: [CGPoint(x: mix(24, 16, k), y: mix(92, 72 - 14 * beat, k)), CGPoint(x: mix(96, 104, k), y: mix(92, 72 + 14 * beat, k))])
    case .peekaboo:
      let k = ease(part(p, 0, 0.14)) - ease(part(p, 0.6, 0.67)), out = hump(part(p, 0.6, 0.8))
      return PetStance(y: 8 * out, scale: CGSize(width: 1, height: 1 - 0.05 * k + 0.08 * out), ears: CGSize(width: 8 * k, height: -8 * k),
                       paws: [CGPoint(x: mix(24, 46, k), y: mix(92, 61, k)), CGPoint(x: mix(96, 74, k), y: mix(92, 61, k))])
    case .dead:
      let fall = part(p, 0.08, 0.24), bounce = 1 - 0.07 * hump(part(p, 0.24, 0.34))
      let k = (fall < 1 ? fall * fall : bounce) * (1 - ease(part(p, 0.78, 0.9)))
      return PetStance(x: 6 * k, y: 10 * hump(part(p, 0.78, 0.95)), tilt: 98 * k, ears: CGSize(width: -10 * k, height: 10 * k))
    case .wave:
      let k = min(ease(part(p, 0, 0.15)), 1 - ease(part(p, 0.85, 1))), side = sin(p * 7 * pi) * k
      return PetStance(tilt: -5 * k, ears: CGSize(width: 0, height: 6 * side),
                       paws: [CGPoint(x: 24, y: 92), CGPoint(x: mix(96, 104 + 8 * side, k), y: mix(92, 44, k))])
    case .dizzy:
      let k = min(part(p, 0, 0.08), 1 - part(p, 0.7, 1)), a = p * 6 * pi
      return PetStance(x: 5 * cos(a) * k, tilt: 11 * sin(a) * k, ears: CGSize(width: -14 * k, height: 14 * k))
    case .sulk:
      let k = ease(part(p, 0, 0.15)) - ease(part(p, 0.75, 0.95)), down = min(part(p, 0, 0.1), 1 - part(p, 0.9, 1))
      return PetStance(scale: CGSize(width: 1, height: 1 - 0.04 * k), turn: pi * k, ears: CGSize(width: -18 * down, height: 18 * down))
    case .love:
      return PetStance(tilt: 6 * sin(p * 4 * pi) * (1 - p), scale: CGSize(width: 1 + 0.04 * hump(p), height: 1 - 0.05 * hump(p)))
    case .laugh:
      return PetStance(y: 5 * abs(sin(p * 9 * pi)) * (1 - p), tilt: -4 * hump(p), ears: CGSize(width: -6 * hump(p), height: 6 * hump(p)))
    }
  }
}

func part(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }
func ease(_ p: Double) -> Double { (1 - cos(.pi * min(max(p, 0), 1))) / 2 }
func hump(_ p: Double) -> Double { sin(.pi * min(max(p, 0), 1)) }
func mix(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
func smooth(_ p: Double, _ a: Double, _ b: Double) -> Double { let t = part(p, a, b); return t * t * (3 - 2 * t) }

/// The hand that drags the pet: how fast it lets go, and whether it was shaken.
public struct PetHand: Sendable {
  private var trail: [(at: TimeInterval, point: CGPoint)] = []
  private var way = 0.0
  private var far = 0.0
  private var turns: [TimeInterval] = []

  public init() {}

  public mutating func move(to point: CGPoint, at time: TimeInterval) {
    if let last = trail.last?.point.x, last != point.x {
      let by = Double(point.x - last), now = by < 0 ? -1.0 : 1.0
      if now != way {
        if abs(far) > 24 { turns.append(time) }
        (way, far) = (now, 0)
      }
      far += by
    }
    trail.append((time, point))
    trail.removeAll { time - $0.at > 0.09 }
    turns.removeAll { time - $0 > 1.5 }
  }

  /// Points a second over the last moment; none when it was held still.
  public func speed(at time: TimeInterval) -> CGVector {
    guard let first = trail.first(where: { time - $0.at <= 0.09 }), let last = trail.last, last.at > first.at else { return .zero }
    let seconds = max(time - first.at, 0.016)
    return CGVector(dx: (last.point.x - first.point.x) / seconds, dy: (last.point.y - first.point.y) / seconds)
  }

  public func shaken(at time: TimeInterval) -> Bool { turns.filter { time - $0 <= 1.5 }.count >= 5 }
}

/// The pet thrown: it slows down, bounces off the edges of its display and rolls to a stop there.
public struct PetFlight: Sendable {
  public static let least = 700.0
  static let most = 2600.0

  public private(set) var center: CGPoint
  public private(set) var bounces = 0
  public private(set) var landed = false
  private var speed: CGVector
  private var tilt = 0.0
  private var hit = 0.0
  private let half: Double
  private let room: CGRect

  /// `size`: the pet's square. `area`: its display, in the same coordinates (y up).
  public init(center: CGPoint, speed: CGVector, size: Double, in area: CGRect) {
    half = size / 2
    room = CGRect(x: area.minX + half, y: area.minY + half, width: max(area.width - size, 0), height: max(area.height - size, 0))
    let k = min(1, Self.most / max(hypot(speed.dx, speed.dy), 1))
    self.speed = CGVector(dx: speed.dx * k, dy: speed.dy * k)
    self.center = CGPoint(x: min(max(center.x, room.minX), room.maxX), y: min(max(center.y, room.minY), room.maxY))
  }

  public mutating func step(_ seconds: Double) {
    guard !landed else { return }
    let dt = min(max(seconds, 0), 0.04), slow = exp(-1.5 * dt)
    let next = CGPoint(x: center.x + speed.dx * dt, y: center.y + speed.dy * dt)
    speed = CGVector(dx: speed.dx * slow, dy: speed.dy * slow)
    tilt += speed.dx * dt / half * 57.3 * 0.5
    hit = max(0, hit - dt * 5)
    center = CGPoint(x: min(max(next.x, room.minX), room.maxX), y: min(max(next.y, room.minY), room.maxY))
    if center.x != next.x { speed.dx *= -0.78; bounces += 1; hit = 1 }
    if center.y != next.y { speed.dy *= -0.78; bounces += 1; hit = 1 }
    guard hypot(speed.dx, speed.dy) < 60 else { return }
    let upright = (tilt / 360).rounded() * 360
    tilt += (upright - tilt) * min(1, dt * 9)
    landed = abs(tilt - upright) < 1
  }

  public var stance: PetStance {
    landed ? PetStance() : PetStance(tilt: tilt, scale: CGSize(width: 1 + 0.16 * hit, height: 1 - 0.16 * hit))
  }
  public var face: PetMood { hit > 0.3 ? .surprised : .laughing }
}
