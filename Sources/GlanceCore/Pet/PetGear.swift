import CoreGraphics
import Foundation

/// The pet turning into a dragon, `p` of the way through (the prototype's `petgear.js`): one clock for the model, the light and the breath.
public struct PetGear: Equatable, Sendable {
  public let p: Double
  /// How far it has grown out of the ball, and opened its wings.
  public let rise, open: Double
  /// The held breath, and the one it lets out: how far along, and how strong.
  public let inhale, exhale, breath: Double
  /// 0 the ball … 1 all of its skin is the dragon's head.
  public let morph: Double
  /// How far each of the eight cracks has run.
  public let cracks: [Double]
  /// Where they run, on the pet's own square with y down.
  public static let crackLines = [
    "M60 50L52 42L55 32L46 26",
    "M60 50L70 41L68 33L78 29",
    "M58 88L48 94L50 101L42 100",
    "M62 88L74 93L72 102",
    "M34 62L26 58L22 64L18 62",
    "M86 64L93 59L98 66L102 64",
    "M36 76L28 80L30 88",
    "M84 77L92 82L89 90",
  ]
  private let up: Bool

  public init(at p: Double, up: Bool = true) {
    (self.p, self.up) = (p, up)
    rise = ease(part(p, 0.12, 0.49))
    open = ease(part(p, 0.425, 0.744))
    inhale = ease(part(p, 0.742, 0.807)) * (1 - ease(part(p, 0.807, 0.846)))
    exhale = part(p, 0.82, 0.958)
    breath = hump(exhale)
    morph = smooth(p, 0.095, 0.415)
    cracks = (0..<8).map { ease(part(p, 0.018 + 0.009 * Double($0), 0.12 + 0.01 * Double($0))) }
  }

  /// From here on the ball is the dragon's head, and shares its light.
  public var isDragon: Bool { p >= 0.095 }
  /// Not backwards: it would breathe the flame in.
  public var fires: Bool { up && breath > 0.05 }
  /// How much of the dragon's own light it stands in, a little warmer and deeper than the ball's. All of it before there is any dragon to see.
  public var light: Double { smooth(p, 0.02, 0.095) }

  public static func seconds(up: Bool) -> Double { up ? 7.2 : 1.9 }
  /// Off again skips the breath: it folds up from just before that.
  public static func progress(_ q: Double, up: Bool) -> Double { up ? q : 0.75 * (1 - q) }
  /// Where in the other show it is when it turns round halfway. Below 0 when that was during the breath.
  public static func start(from p: Double, up: Bool) -> Double { up ? p : p >= 1 ? 0 : 1 - p / 0.75 }

  public static func face(at q: Double, up: Bool) -> PetMood {
    up ? (q < 0.06 ? .curious : q < 0.42 ? .sleeping : .idle) : (q < 0.44 ? .idle : q < 0.94 ? .sleeping : .done)
  }

  /// It crouches, stands up, settles, and fills its chest.
  public var stance: PetStance {
    let load = hump(part(p, 0, 0.19)), settle = hump(part(p, 0.41, 0.52))
    return PetStance(y: 3 * hump(rise) + 3 * inhale,
                     scale: CGSize(width: 1 + 0.085 * load + 0.035 * settle + 0.04 * inhale, height: 1 - 0.12 * load - 0.06 * settle + 0.055 * inhale - 0.025 * breath),
                     ears: CGSize(width: -9 * load, height: 9 * load))
  }
}

/// How the dragon wears each of the pet's faces.
public struct PetDragonLook: Equatable, Sendable {
  public enum Eye: Sendable { case slit, happy, heart, swirl, cross }
  public var eye = Eye.slit
  /// 0 shut … 1 open.
  public var lid = 1.0
  /// The head's height, its nod in degrees and the jaw's.
  public var lift = 1.0, nod = 0.0, jaw = 0.0
  /// Folded while nothing much happens.
  public var wings = 0.14
  /// Where it looks, when that isn't at the pointer.
  public var look: CGVector?

  public init(_ mood: PetMood) {
    switch mood {
    case .idle, .meeting: break
    case .speaking: wings = 0.5
    case .thinking: nod = 13; look = CGVector(dx: -0.6, dy: -1)
    case .reading: nod = -9; lid = 0.8; look = CGVector(dx: -0.4, dy: 1)
    case .listening: lid = 1.2; nod = 7
    case .waiting: lid = 1.2
    case .surprised: lid = 1.3; jaw = 13; wings = 0.9
    case .curious: nod = 9; lid = 1.1
    case .done: eye = .happy; jaw = 6; nod = 5; wings = 0.9
    case .laughing: eye = .happy; jaw = 17; nod = 9; wings = 0.9
    case .error: lift = 0.72; nod = -10; lid = 0.7
    case .sulky: lift = 0.8; nod = -8; lid = 0.5
    case .sleeping: lift = 0.12; lid = 0; nod = -4; wings = 0.12
    case .love: eye = .heart; jaw = 5; wings = 0.9
    case .dizzy: eye = .swirl; jaw = 8
    case .dead: eye = .cross; jaw = 14
    }
  }
}
