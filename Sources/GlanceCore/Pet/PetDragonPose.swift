import CoreGraphics
import Foundation

/// What the dragon does in one moment (the prototype's `how`), for `PetDragonRig` and its shaders.
public struct PetDragonPose: Equatable, Sendable {
  /// Seconds, for what never stops.
  public var time = 0.0
  public var gear = PetGear(at: 1)
  /// 0 folded … 0.9 open, and the beat in degrees.
  public var wings = 0.9, flap = 0.0
  /// The head's height, its nod and the jaw, in degrees.
  public var lift = 1.0, nod = 0.0, jaw = 0.0
  /// A front paw up, its wave, and the wing held before its face.
  public var paw = 0.0, wag = 0.0, hide = 0.0
  public var eye = PetDragonLook.Eye.slit, lid = 1.0
  /// Turned with a trick: the neck, the tail, and the whole of it through the depth.
  public var twist = 0.0, tail = 0.0, pitch = 0.0
  /// The tail wound up, treading on the spot and how many steps in, and how much it flies.
  public var coil = 0.0, knead = 0.0, step = 0.0, fly = 0.0
  /// −1…1 each way, x to the right as seen, y down.
  public var look = CGVector.zero
  /// 1 to the left … −1 to the right.
  public var facing = 1.0

  public init() {}

  /// It follows a trick through with the rest of its skeleton.
  mutating func follow(_ trick: PetTrick, _ p: Double) {
    let arc = hump(p), sway = sin(p * 8 * .pi)
    switch trick {
    case .flip:
      pitch = -2 * .pi * ease(part(p, 0.2, 0.8))
      wings *= 1 - 0.93 * pow(hump(part(p, 0.09, 0.9)), 0.55)
      lift -= 0.36 * arc
      tail = -0.35 * arc
    case .spin:
      wings *= 1 - 0.66 * arc
      tail = -0.45 * arc
      twist = 0.24 * sin(p * 4 * .pi)
    case .wave:
      twist = -0.13 * sin(7 * p * .pi) * arc
      flap += 8 * sin(p * 4 * .pi) * arc
      tail = 0.18 * sway * arc
    case .dance:
      twist = 0.38 * sway * arc
      nod += 10 * cos(8 * .pi * p) * arc
      flap = 16 * sway
      tail = -0.28 * sway * arc
    case .dead:
      let fall = ease(part(p, 0.04, 0.29)) - ease(part(p, 0.76, 0.95))
      wings *= 1 - 0.94 * fall
      tail = 0.12 * fall
      pitch = 0.16 * fall
      lift -= 0.23 * fall
    case .peekaboo:
      lift -= 0.14 * hide
      flap = (1 - hide) * flap + 12 * hump(part(p, 0.6, 0.87))
    case .dizzy, .sulk, .love, .laugh: break
    }
  }
}

/// Goes over softly from one look to the next.
public struct PetDragonEase: Sendable {
  private var last: Double?
  private var lift = 1.0, nod = 0.0, jaw = 0.0, wings = 0.9, beat = 0.0, sway = 0.0, facing = 1.0, lookX = 0.0, lookY = 0.0

  public init() {}

  /// `gaze`: towards the pointer, −1…1 each way (y down). `mouth`: how far open while it talks. `beats`: it is being carried. `jumps`: there at once.
  public mutating func pose(_ mood: PetMood, gear: PetGear, stance: PetStance, act: (trick: PetTrick, part: Double)?, habit: (habit: PetHabit, part: Double)? = nil, gaze: CGVector, facing side: Double, mouth: Double?,
                            beats: Bool, jumps: Bool, at t: Double) -> PetDragonPose {
    let changes = gear.p < 1, want = PetDragonLook(changes ? .idle : mood), flies = habit?.habit == .hover
    let passed = min(max(t - (last ?? t), 0), 0.05), soft = jumps ? 1 : 1 - exp(-passed / 0.12)
    func go(_ value: inout Double, _ to: Double, _ k: Double) { value += (to - value) * k }
    // It keeps its aim through the change, and starts on the side the pointer is on.
    if last == nil { facing = side } else if !changes, !flies { go(&facing, side, soft) }
    last = t
    go(&lift, want.lift, soft)
    go(&nod, want.nod, soft)
    go(&jaw, mouth.map { $0 * 3.4 } ?? want.jaw, max(soft, 0.45))
    // Folded, unless it feels something; every trick opens them.
    go(&wings, changes || act != nil || stance.y > 20 ? 0.9 : want.wings, jumps ? 1 : 1 - exp(-passed / 0.3))
    go(&sway, changes || mood == .sleeping ? 0 : 1, soft)
    go(&beat, beats || stance.y > 20 ? 1 : 0, soft)
    let to = want.look ?? (changes || flies || mood == .sleeping ? .zero : CGVector(dx: gaze.dx * side, dy: gaze.dy))
    go(&lookX, to.dx, soft)
    go(&lookY, to.dy, soft)

    let p = gear.p, raised = stance.paws.map { part(92 - $0[1].y, 0, 48) } ?? 0
    let blink = changes ? ease(part(p, 0.304, 0.394)) : want.eye != .slit ? 1 : 1 - 0.96 * pow(hump(part(t.truncatingRemainder(dividingBy: 5.2), 4.96, 5.2)), 2)
    var pose = PetDragonPose()
    (pose.time, pose.gear, pose.eye, pose.facing) = (t, gear, want.eye, facing)
    pose.hide = stance.paws.map { part($0[0].x, 26, 46) * part(94 - $0[1].x, 0, 20) } ?? 0
    pose.paw = pose.hide > 0 ? 0 : raised
    pose.wag = stance.paws.map { ($0[1].x - 104) / 8 } ?? 0
    pose.wings = gear.open * wings
    pose.flap = 2.6 * sin(t * 1.5) * gear.open + beat * 22 * sin(t * 15) + 7 * hump(part(p, 0.5, 0.75)) - 4 * hump(part(p, 0.75, 0.83)) + 5 * gear.breath
    pose.lift = lift
    pose.nod = nod - 16 * hump(part(p, 0.18, 0.44)) + 7 * hump(part(p, 0.4, 0.61)) + 13 * gear.inhale + 24 * gear.breath + 0.9 * (mouth ?? 0)
    pose.jaw = max(jaw, 11 * gear.inhale + 27 * gear.breath)
    pose.lid = want.lid * blink
    pose.look = CGVector(dx: lookX * facing, dy: lookY)
    pose.tail = sway * (0.07 * sin(t * 0.85) + 0.035 * sin(t * 1.9))
    if let act { pose.follow(act.trick, act.part) } else if let habit { pose.follow(habit.habit, habit.part) }
    return pose
  }
}

/// The sparks that go up round the dragon for as long as it is awake: nine, each at its own pace.
public enum PetEmbers {
  public static func at(_ t: Double) -> [(place: CGPoint, radius: Double, shown: Double)] {
    (0..<9).map { i in
      let q = fraction(t * (0.22 + 0.1 * random(i)) + random(i + 5)), side = i % 2 == 1 ? -1.0 : 1
      return (CGPoint(x: 60 + side * (69 + 44 * random(i + 11)) + 7 * sin(t * 2 + Double(i)), y: 106 - 150 * q), 0.6 + 0.9 * random(i + 3), 0.85 * hump(q))
    }
  }

  public static func fraction(_ v: Double) -> Double { v - v.rounded(.down) }
  /// The same number for the same `n`, 0…1.
  public static func random(_ n: Int) -> Double { fraction(sin(Double(n) * 127.1) * 43758.5453) }
}
