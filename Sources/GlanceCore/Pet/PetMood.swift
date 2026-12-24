import Foundation

/// The pet's face for each of the orbs' modes (the replica's `pet.js`), on a 120-unit square with y down.
public enum PetMood: String, CaseIterable, Sendable {
  case idle, thinking, reading, speaking, listening, waiting, meeting, done, error, sleeping
  /// What it feels, over the orb's mode (`PetTrick`, `PetScript`).
  case love, laughing, surprised, curious, sulky, dizzy, dead

  /// From `OrbAttention.mode`. `working` looks like thinking, as on the orbs.
  public init(mode: String) { self = mode == "working" ? .thinking : PetMood(rawValue: mode) ?? .idle }

  public enum Eyes: Sendable { case open, wide, happy, shut, huge, half, heart, squeezed, spiral, crossed }

  public var eyes: Eyes {
    switch self {
    case .listening, .waiting: .wide
    case .done: .happy
    case .sleeping: .shut
    case .love: .heart
    case .laughing: .squeezed
    case .surprised: .huge
    case .sulky: .half
    case .dizzy: .spiral
    case .dead: .crossed
    default: .open
    }
  }

  /// One raised brow, one bigger eye.
  public var rightEye: Eyes { self == .curious ? .wide : eyes }

  /// Light, middle and dark of its skin: the orbs' own colours for each mode.
  public var skin: [Int] {
    switch self {
    case .thinking: [0xA6E6E9, 0x2A8F94, 0x0F4448]
    case .reading: [0xF5DC9C, 0xD9A441, 0x7A5212]
    default: [0xFFB99E, 0xE8643C, 0x8E2F12]
    }
  }

  /// The light round it.
  public var glow: Int {
    switch self {
    case .thinking: 0x2A8F94
    case .reading: 0xD9A441
    case .done: 0x2EA043
    case .error: 0xD9402F
    case .listening: 0xFFFFFF
    default: 0xE8643C
    }
  }

  /// Nil while it talks: that mouth moves.
  public var mouth: String? {
    switch self {
    case .idle, .meeting: "M54 77q6 5 12 0"
    case .thinking: "M57 78.5h7"
    case .reading: "M56 78q4 2.5 8 0"
    case .speaking: nil
    case .listening: "M57 79a3 3.4 0 1 0 6 0a3 3.4 0 1 0 -6 0"
    case .waiting: "M53 77q7 7 14 0"
    case .done: "M51 75q9 11 18 0"
    case .error: "M54 81q6 -5 12 0"
    case .sleeping: "M57 77q3 2 6 0"
    case .love: "M51 77q9 10 18 0"
    case .laughing: "M50 74h20c0 14 -20 14 -20 0z"
    case .surprised: "M56.5 80a3.5 4.5 0 1 0 7 0a3.5 4.5 0 1 0 -7 0"
    case .curious: "M56 78q5 2 8 -1"
    case .sulky: "M54 81q6 -4 12 0"
    case .dizzy: "M50 79q3.3 -4 6.6 0t6.6 0t6.6 0"
    case .dead: "M54 77h12"
    }
  }

  /// An open mouth, filled in.
  public var mouthIsOpen: Bool { [.listening, .laughing, .surprised].contains(self) }

  public var brows: String? {
    switch self {
    case .waiting: "M38 47q7 -4 13 -1M82 47q-7 -4 -13 -1"
    case .meeting: "M38 48q7 -4 13 -1M82 48q-7 -4 -13 -1"
    case .error: "M38 50q7 -1 12 -6M82 50q-7 -1 -12 -6"
    case .thinking: "M69 47q7 -5 13 -1"
    case .surprised: "M37 42q7 -5 14 -2M83 42q-7 -5 -14 -2"
    case .curious: "M68 44q7 -6 14 -1"
    case .sulky: "M37 49l14 4M83 49l-14 4"
    default: nil
    }
  }

  public static let ears = ["M24 48C20 30 23 17 30 16c8 -1 18 8 24 18z", "M96 48c4 -18 1 -31 -6 -32c-8 -1 -18 8 -24 18z"]
  /// A closed eye, from its middle: smiling, or asleep.
  public static let happyEye = "M-7 2q7 -9 14 0"
  public static let shutEye = "M-6.5 0q6.5 5 13 0"
  public static let heartEye = "M0 9c-13 -8 -10 -18 -4.5 -18c2.6 0 4 1.8 4.5 3.4c0.5 -1.6 1.9 -3.4 4.5 -3.4c5.5 0 8.5 10 -4.5 18z"
  /// The left one, "›"; the right one is its mirror.
  public static let squeezedEye = "M-5 -6l9 6l-9 6"
  public static let halfEye = "M-7 -2h14c0 11.3 -14 11.3 -14 0z"
  public static let lidLine = "M-8.5 -2h17"
  public static let spiralEye = "M0 0c1.5 -2 4 0 3 2.5c-1.5 3 -7 2.5 -7.5 -1.5c-0.5 -5 5 -8 9 -5.5c5 3 4.5 10.5 -0.5 13"
  public static let crossedEye = "M-5 -5l10 10M5 -5l-10 10"
  public static let tongue = "M59 78.5h8v7a4 4 0 0 1 -8 0z"

  /// For its tooltip and VoiceOver.
  public var words: String {
    switch self {
    case .idle: "Ready"
    case .thinking: "Thinking"
    case .reading: "Reading"
    case .speaking: "Talking"
    case .listening: "Listening"
    case .waiting: "Needs you"
    case .meeting: "Meeting soon"
    case .done: "Finished"
    case .error: "Something failed"
    case .sleeping: "Asleep"
    case .love: "Loves that"
    case .laughing: "Laughing"
    case .surprised: "Surprised"
    case .curious: "Curious"
    case .sulky: "Sulking"
    case .dizzy: "Dizzy"
    case .dead: "Playing dead"
    }
  }
}

/// How far each part has moved `t` seconds after the face changed (the replica's keyframes). At rest: `PetPose()`.
public struct PetPose: Equatable, Sendable {
  /// The body, about its foot.
  public var scale = CGSize(width: 1, height: 1)
  public var lift = 0.0
  /// The eyes' height, 1 open.
  public var lids = 1.0
  public var eyes = CGVector.zero
  /// The talking mouth.
  public var talk = CGSize(width: 0.95, height: 0.75)
  /// 0 none … 1 gone: the ring going out.
  public var ring: Double?

  public init(_ mood: PetMood = .idle, at t: Double? = nil) {
    if mood == .thinking { eyes = CGVector(dx: 3, dy: -4) }
    guard let t else { return }
    let breath = mood == .sleeping ? 6.5 : 4.0
    switch mood {
    case .waiting: hop((t / 3.2).truncatingRemainder(dividingBy: 1))
    case .done where t < 1.4: hop((t / 0.7).truncatingRemainder(dividingBy: 1))
    default:
      let s = Self.swing(t, over: breath)
      scale = CGSize(width: 1 + 0.015 * s, height: 1 - 0.02 * s)
    }
    let blink = (t / 5.2).truncatingRemainder(dividingBy: 1)
    if blink > 0.94, mood.eyes == .open || mood.eyes == .wide { lids = 1 - 0.92 * (1 - abs(blink - 0.97) / 0.03) }
    if mood == .reading { eyes.dx = 8 * Self.swing(t, over: 3.6) - 4 }
    if mood == .speaking {
      let s = Self.swing(t, over: 0.84)
      talk = CGSize(width: 0.9 + 0.1 * s, height: 0.35 + 0.8 * s)
    }
    if [.listening, .waiting, .speaking].contains(mood) { ring = (t / 1.8).truncatingRemainder(dividingBy: 1) }
  }

  /// 0 … 1 … 0 once a period, eased at both ends.
  private static func swing(_ t: Double, over period: Double) -> Double { (1 - cos(2 * .pi * t / period)) / 2 }

  private mutating func hop(_ p: Double) {
    let keys: [(at: Double, x: Double, y: Double, up: Double)] =
      [(0, 1, 1, 0), (0.76, 1, 1, 0), (0.80, 1.05, 0.93, 0), (0.87, 0.97, 1.04, 9), (0.94, 1.04, 0.95, 0), (1, 1, 1, 0)]
    guard let next = keys.firstIndex(where: { $0.at > p }), next > 0 else { return }
    let (a, b) = (keys[next - 1], keys[next])
    let part = (p - a.at) / (b.at - a.at), k = (1 - cos(.pi * part)) / 2
    scale = CGSize(width: a.x + (b.x - a.x) * k, height: a.y + (b.y - a.y) * k)
    lift = a.up + (b.up - a.up) * k
  }
}
