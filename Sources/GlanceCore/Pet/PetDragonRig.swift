import CoreGraphics
import simd

/// Where each part of the dragon is in one moment (the prototype's `petdragon3d.js` and its stage in `pet3d.js`). In the pet's own units about the
/// middle of its square, y up, facing +z.
public struct PetDragonRig: Sendable {
  /// A wing's joints, from its shoulder: the sails and ribs between them are drawn from these.
  public struct Wing: Sendable {
    /// Its shoulder on the dragon, and how grown it is.
    public let frame: simd_float4x4
    public var elbow = SIMD3<Float>(), wrist = SIMD3<Float>(), hem = SIMD3<Float>()
    /// Each finger is a curve from the wrist, bowed towards this, to its tip.
    public var bows: [SIMD3<Float>] = [], tips: [SIMD3<Float>] = []
  }

  public static let count = 61, firstOfWings = 39
  /// What a vertex goes with (dragon.js bakes them in this order): 25 bones, the tail flame's five plumes, the head, chin and throat, both eyes, upper
  /// and lower lids, then each wing's arm, joints, claws, spur and bands.
  public let places: [simd_float4x4]
  /// Left and right; nil until they grow.
  public let wings: [Wing?]
  /// Where the ball hangs on its way to be the head.
  public let ball: simd_float4x4
  /// In front of its lips as it is seen, on the pet's square with y down.
  public let mouth: CGPoint

  private typealias M = PetRig

  public init(_ pose: PetDragonPose, stance: PetStance, trick: PetTrick?) {
    let gear = pose.gear, t = Float(pose.time), rad = Float.pi / 180, dir = Float(pose.facing), fly = Float(pose.fly), near: Float = dir >= 0 ? 1 : -1
    // Lying down it makes room for the badge.
    let lying = trick == .dead ? Float(stance.tilt / 98) : 0, rise = Float(smooth(gear.p, 0.12, 0.49))
    let wide = Float(stance.scale.width), tall = Float(stance.scale.height)
    var stage = M.move(Float(stance.x) - 24 * lying, Float(stance.y) - 6, 0) * M.turn(z: trick == .flip || lying != 0 ? 0 : -Float(stance.tilt) * rad)
    stage = stage * M.move(0, -44, 0) * M.size(wide, tall, wide) * M.turn(y: -(0.49 + 0.52 * fly) * dir * Float(smooth(gear.p, 0.15, 0.55)) + Float(stance.turn)) * M.size(0.95, 0.95, 0.95)
    // Tricks in the air go round its chest, grounded ones scale from the soles of its feet.
    stage = stage * M.move(0, 54 - 18 * lying, 0) * M.turn(z: 1.6 * lying * near) * M.turn(x: Float(pose.pitch))
      * M.size(1 - 0.11 * fly, 1 - 0.11 * fly, 1 - 0.11 * fly) * M.move(0, -54, 0)

    // The body grows under the head, which stays where the ball was. Its feet stay on the ground.
    let size = 0.26 + 0.74 * rise, breadth = 0.38 + 0.62 * rise.squareRoot(), tuck = 17 * (1 - Self.step(rise, 0.015, 0.24))
    stage = stage * M.move(0, tuck, 0) * M.size(breadth, size, breadth) * M.move(0, 0, 4)

    let rest = Self.rest, lx = Float(pose.look.dx), ly = Float(pose.look.dy), low = Float(1 - pose.lift), twist = Float(pose.twist), tail = Float(pose.tail), breath = sin(t * 1.5)
    var turns = [simd_float4x4](repeating: matrix_identity_float4x4, count: 25)
    for (i, bend) in [Float(0), 0.1, 0.34, 0.62, 0.78].enumerated() {
      turns[i] = Self.turn(ly * 0.032 - 0.006 * breath * rise + low * bend + (i > 1 ? 0.105 * fly : 0), lx * 0.055 + twist * 0.17, -lx * 0.013)
    }
    // It leans forward from the hip to fly, and the hind legs stay behind.
    let lean = 0.57 * fly, wind = max(0, Float(pose.coil)), snap = max(0, -Float(pose.coil))
    turns[5] = M.turn(x: lean)
    turns[7] = Self.turn(0.28 * fly + 0.34 * wind + 0.19 * snap, 0.39 * (1 - dir) * (1 - fly), 0)
    for i in 8..<13 {
      let k = Float(i), curl = (i < 11 ? 0.21 : -0.16) * wind - (i < 10 ? 0 : 0.47) * snap - (i < 10 ? -0.05 : 0.59) * fly
      turns[i] = Self.turn(0.023 * sin(t * 0.9 - k * 0.5) - 0.34 * (1 - rise) + curl, 0.07 * sin(t * 0.8 - k * 0.6) + dir * tail * (i < 11 ? 0.86 : 0.42), 0.03 * sin(t * 0.7 - k * 0.4))
    }
    // The paw on the side it is seen from.
    let first = near > 0 ? 13 : 16, paw = Float(pose.paw)
    turns[first] = Self.turn(-paw, 0, near * 0.85 * paw)
    turns[first + 1] = Self.turn(-1.25 * paw, 0, Float(pose.wag) * paw * 0.45)
    let treads = Float(pose.knead)
    if treads > 0 || fly > 0 { for leg in 0..<4 { Self.step(leg, &turns, treads: treads, fly: fly, phase: Float(pose.step), lean: lean) } }
    var bones = turns
    for i in Self.order {
      let up = Self.parent[i]
      bones[i] = (up.map { bones[$0] * M.move(i == 5 ? Self.tipped(rest[5] - rest[6], lean) : rest[i] - rest[$0]) } ?? stage * M.move(rest[i])) * turns[i]
    }
    var places = zip(bones, rest).map { $0 * M.move(-$1) }

    let flame = bones[12] * M.turn(y: -0.9 + (1 - dir) * 0.43)
    for i in 0..<5 {
      let k = i < 3 ? Float(i) : 0
      places.append(flame * M.turn(x: 0.08 * sin(t * 5 - k)) * M.size(1, 0.76 + 0.06 * sin(t * 7 + k) + (gear.fires ? 0.13 : 0), 1))
    }

    // ── The head ──
    let headY = 44 / 0.95 + (rest[0].y - 44 / 0.95) * pow(rise, 1.65)
    let neck = bones[0] * M.move(0, (headY - tuck) / size - rest[0].y, -46 * (1 - rise))
      * Self.turn((0.07 + ly * 0.14 + 0.02 * sin(t * 0.8) - low * 1.62 - Float(pose.nod) * rad) * rise - lean - 0.3 * fly,
                  (-dir * 0.12 + lx * 0.14 + twist * 0.4 + dir * fly * 0.21) * rise, 0)
      * M.size(1.12 / breadth, 1.12 / size, 1.12 / breadth)
    ball = neck * M.size(1 / (0.95 * 1.12), 1 / (0.95 * 1.12), 1 / (0.95 * 1.12))
    let grown = Self.step(Float(gear.morph), 0.1, 0.94), head = neck * M.size(0.65 + 0.35 * grown, 0.48 + 0.52 * grown, 0.43 + 0.57 * grown)
    let jaw = Float(pose.jaw) * rad, gap = sin(jaw) * 14
    places += [head, head * M.move(0, -9, 10) * M.turn(x: jaw) * M.move(0, 9, -10), head * M.move(0, -11 - gap * 0.58, 17) * M.size(14, 4 + gap, 9)]
    let sides: [Float] = [1, -1], lids = pose.lids, calm: Float = pose.picture == .shut || pose.picture == .happy ? 0 : 1
    let eyes = sides.map { s in head * M.move(s * 15.6, 4, 15.4) * Self.lay([0, 0, 1], along: [s * 0.69, 0.04, 0.72]) }
    places += zip(sides, eyes).map { s, eye in eye * Self.turn(calm * ly * 0.16, calm * lx * 0.14 - s * 0.19, pose.eye == .swirl ? -t * 4 * s : 0) }
    places += zip(sides, eyes).map { s, eye in eye * Self.turn(-1.04 * lids, 0, s * 0.15) }
    places += eyes.map { $0 * M.turn(x: 1.1 * lids) }
    let lips = head * SIMD4(0, -10 - gap, 39 - gap * 0.3, 1), nearer = 1500 / (1500 - lips.z)
    mouth = CGPoint(x: Double(60 + lips.x * nearer), y: Double(60 - lips.y * nearer))

    // ── The wings ──
    let growth = Float(smooth(gear.p, 0.34, 0.51)), unfurl = 1 - Float(smooth(gear.p, 0.72, 0.79))
    var wings: [Wing?] = []
    for s in sides {
      guard growth > 0.001 else {
        wings.append(nil)
        places += [simd_float4x4](repeating: simd_float4x4(), count: 11)
        continue
      }
      let socket = Self.at(83, 57, s * 17)
      let (wing, parts) = Self.wing(s, in: bones[5] * M.move(socket - rest[5]) * M.size(growth, growth, growth), hem: Self.at(112, 83, s * 10) - socket,
                                    open: Float(pose.wings), beat: Float(pose.flap) * rad, hide: s == near ? Float(pose.hide) : 0, unfurl: unfurl)
      wings.append(wing)
      places += parts
    }
    (self.places, self.wings) = (places, wings)
  }

  // MARK: Wings

  /// Directions for its left side (spread, folded, held before its face), and how long.
  private typealias Joint = (spread: SIMD3<Float>, folded: SIMD3<Float>, held: SIMD3<Float>, long: Float)
  private static let arm: Joint = ([0.85, 0.54, -0.24], [0.25, 0.5, -0.83], [0.62, 0.6, 0.5], 34)
  private static let fore: Joint = ([0.61, 0.84, 0.24], [0.1, 0.78, 0.6], [0.12, 0.92, 0.36], 50)
  private static let fingers: [Joint] = [
    ([0.65, 0.75, -0.08], [0.14, -0.5, -0.86], [-0.12, 0.42, 0.9], 92), ([0.92, 0.34, -0.17], [0.17, -0.62, -0.77], [-0.16, 0.02, 0.99], 98),
    ([0.95, -0.12, -0.28], [0.2, -0.74, -0.64], [-0.12, -0.38, 0.92], 90), ([0.78, -0.57, -0.34], [0.2, -0.86, -0.46], [-0.02, -0.75, 0.66], 72),
  ]

  /// The wrist rises first, then the fingers fan apart one after the other.
  private static func wing(_ s: Float, in frame: simd_float4x4, hem: SIMD3<Float>, open: Float, beat: Float, hide: Float, unfurl: Float) -> (Wing, [simd_float4x4]) {
    func way(_ joint: Joint, _ k: Float, _ amount: Float) -> SIMD3<Float> {
      var d = mix(joint.folded, joint.spread, t: amount)
      // Outwards before up: a folded tip would cut through its back halfway.
      if k > 1 { d.x += 0.35 * unfurl * sin(.pi * amount / 0.9) }
      d = mix(d, joint.held, t: hide)
      if k > 1 { d.x -= 0.45 * hide }
      d = normalize(d)
      let c = cos(beat * k), n = sin(beat * k)
      return [(d.x * c - d.y * n) * s, d.x * n + d.y * c, d.z]
    }
    let folds = 0.64 + 0.36 * open, long = folds + (0.94 - folds) * hide
    var wing = Wing(frame: frame)
    wing.hem = hem
    wing.elbow = way(arm, 0.6, open) * arm.long * long
    wing.wrist = wing.elbow + way(fore, 1, open) * fore.long * long
    wing.elbow.z += 12 * hide
    wing.wrist.z += 34 * hide
    let elbow = wing.elbow, wrist = wing.wrist
    for (i, finger) in fingers.enumerated() {
      let k = Float(i), lag = 0.036 + k * 0.06, late = min(max((open - lag) / (1 - lag / 0.9), 0), 0.9)
      let tip = wrist + way(finger, 1.25 + k * 0.12, open + (late - open) * unfurl) * finger.long * long
      wing.tips.append(tip)
      wing.bows.append(mix(wrist, tip, t: 0.5) + SIMD3(s * (i > 0 ? 9 : -6), 17 - 2 * k, 9) * (open * 0.9 + 0.1))
    }

    let y: SIMD3<Float> = [0, 1, 0]
    func stick(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> simd_float4x4 { frame * M.move(a) * lay(y, along: b - a) * M.size(1, length(b - a), 1) }
    var parts = [stick(.zero, elbow), stick(elbow, wrist), frame * M.move(elbow), frame * M.move(wrist)]
    for i in 0..<4 {
      func on(_ u: Float) -> SIMD3<Float> { wrist * (1 - u) * (1 - u) + wing.bows[i] * 2 * (1 - u) * u + wing.tips[i] * u * u }
      parts.append(frame * M.move(on(0.992)) * lay(y, along: on(1.04) - on(0.992)))
    }
    parts.append(frame * M.move(wrist) * lay(y, along: [-s * 0.19, 0.95, 0.2]))
    for k: Float in [0.46, 0.62] { parts.append(frame * M.move(mix(elbow, wrist, t: k)) * lay([0, 0, 1], along: wrist - elbow)) }
    return (wing, parts)
  }

  // MARK: The legs

  /// Each leg, seen from the side, reaches for where its foot goes: up and down on the spot, or tucked in the air. Front elbows fold back, rear knees
  /// forward, and the foot stays level (the prototype's `stride`, without the run).
  private static func step(_ leg: Int, _ turns: inout [simd_float4x4], treads: Float, fly: Float, phase: Float, lean: Float) {
    let first = 13 + 3 * leg, rear = leg > 1, cycle = (phase + (leg % 2 == 1 ? 0.5 : 0) + (rear ? 0.58 : 0)).truncatingRemainder(dividingBy: 1)
    let lift = pow(sin(.pi * min(max((cycle - 0.36) / 0.64, 0), 1)), 2), parent = rear ? 0 : lean
    let joint = tipped(rest[first] - rest[6], parent) + rest[6], upper = rest[first + 1] - rest[first], lower = rest[first + 2] - rest[first + 1]
    let a = simd_length(SIMD2(upper.y, upper.z)), b = simd_length(SIMD2(lower.y, lower.z))
    let down = joint.y - (rear ? 8 : 10) - 17 * lift * treads - fly * (rear ? 14 : 10), forward = simd_mix(rear ? -27 : 35, rear ? -47 : 34, fly) - joint.z
    let d = min(max(hypot(forward, down), abs(a - b) + 0.01), a + b - 0.01), base = atan2(forward, down), bend: Float = rear ? 1 : -1
    func corner(_ v: Float) -> Float { acos(min(max(v, -1), 1)) }
    let top = atan2(upper.z, -upper.y) - base - bend * corner((a * a + d * d - b * b) / (2 * a * d))
    let bottom = atan2(lower.z, -lower.y) - base + bend * corner((b * b + d * d - a * a) / (2 * b * d)), much = treads + fly
    turns[first] = M.turn(x: (top - parent) * much)
    turns[first + 1] = M.turn(x: (bottom - top) * much)
    turns[first + 2] = M.turn(x: -bottom * much + treads * lift * 0.42 + fly * (rear ? 1.5 : 0.72))
  }

  private static func tipped(_ v: SIMD3<Float>, _ by: Float) -> SIMD3<Float> { [v.x, v.y * cos(by) - v.z * sin(by), v.y * sin(by) + v.z * cos(by)] }

  // MARK: The skeleton

  /// A place in the drawing (x right, y down, the ground at 120), `side` to its left.
  private static func at(_ x: Float, _ y: Float, _ side: Float) -> SIMD3<Float> { [side, 120 - y, 84 - x] }
  /// From the head's joint down the back to the tip of the tail, then three for each leg: front left, front right, back left, back right.
  private static let rest: [SIMD3<Float>] = [
    (42, 12, 0), (51, 13, 0), (60, 23, 0), (61, 36, 0), (60, 51, 0), (68, 70, 0), (89, 84, 0), (111, 96, 1), (135, 106, 7), (160, 110, 18), (180, 104, 29), (189, 89, 34), (185, 73, 34),
  ].map { at($0.0, $0.1, $0.2) } + [[(68, 66, 15), (69, 85, 19), (55, 110, 18)], [(108, 86, 18), (89, 98, 25), (105, 112, 25)]].flatMap { (leg: [(Float, Float, Float)]) in
    [Float(1), -1].flatMap { s in leg.map { at($0.0, $0.1, s * $0.2) } }
  }
  /// It all hangs from the hip: the neck goes one way, the tail the other.
  private static let parent: [Int?] = (0..<25).map { i in i == 6 ? nil : i < 6 ? i + 1 : i < 13 ? i - 1 : (i - 13) % 3 > 0 ? i - 1 : i < 19 ? 5 : 6 }
  private static let order = [6, 5, 4, 3, 2, 1, 0] + Array(7..<25)

  private static func step(_ v: Float, _ a: Float, _ b: Float) -> Float { let t = min(max((v - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
  private static func turn(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 { M.turn(x: x) * M.turn(y: y) * M.turn(z: z) }
  private static func lay(_ from: SIMD3<Float>, along way: SIMD3<Float>) -> simd_float4x4 { simd_float4x4(simd_quatf(from: from, to: normalize(way))) }
}

public extension PetDragonPose {
  /// The pictures of its eyes, in the order they are baked.
  enum Picture: Int, Sendable { case iris, heart, swirl, shut, happy, cross }
  var picture: Picture {
    switch eye {
    case .slit: lid < 0.05 ? .shut : .iris
    case .happy: .happy
    case .heart: .heart
    case .swirl: .swirl
    case .cross: .cross
    }
  }
  /// How far its lids are drawn back. An eye that stays closed, or shows what it feels, has them out of the way.
  internal var lids: Float { picture == .iris ? Float(min(lid, 1.3) * 0.96) : 1 }
}

private extension PetRig {
  static func move(_ by: SIMD3<Float>) -> simd_float4x4 { move(by.x, by.y, by.z) }
}
