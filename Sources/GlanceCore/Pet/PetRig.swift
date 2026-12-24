import CoreGraphics
import simd

/// Where each part of the 3D pet is in one moment (the prototype's `petball3d.js`). In the pet's own units about the middle of its square, y up,
/// facing +z.
public struct PetRig: Sendable {
  /// What the one round shape is used for.
  public enum Bead: Sendable { case paw, toe, eye, lit }

  /// The body, its left ear and its right one.
  public var bones: [simd_float4x4]
  /// Paws first: they are the ones that throw a shadow.
  public var beads: [(kind: Bead, at: simd_float4x4)] = []

  private static let radius: Float = 42

  /// `act`: the trick under way, and how much of it is done. `look`: −1…1 each way, y down. `place`: on the dragon's neck, where its own place
  /// doesn't count, `morph` of the way to its head.
  public init(_ mood: PetMood, pose: PetPose = PetPose(), stance: PetStance = PetStance(), act: (trick: PetTrick, part: Double)? = nil, look: CGVector = .zero,
              in place: simd_float4x4? = nil, morph: Double = 0) {
    let r = Self.radius, part = act?.part ?? 0, angle = Float(stance.tilt * .pi / 180)
    // A backflip goes through the depth; a dance leads with one side.
    let flips = act?.trick == .flip, dance = act?.trick == .dance ? Float(sin(part * 8 * .pi) * sin(part * .pi)) : 0
    let wide = Float(stance.scale.width * pose.scale.width), tall = Float(stance.scale.height * pose.scale.height)
    // Turned about its middle, squashed from its feet.
    let feet = (place ?? Self.move(Float(stance.x), Float(stance.y) - 6, 0)) * Self.move(0, Float(pose.lift), 0) * Self.turn(x: flips ? angle : 0) * Self.turn(y: dance * 0.37) * Self.turn(z: flips ? 0 : -angle)
      * Self.move(0, -r, 0) * Self.size(wide, tall, wide)
    let nod: Float = switch mood { case .thinking: -0.14; case .reading: 0.14; case .sleeping: 0.2 * Float(1 - morph); default: 0 }
    let head = feet * Self.move(0, r, 0) * Self.turn(y: Float(stance.turn + look.dx * 0.44)) * Self.turn(x: Float(look.dy) * 0.3 + nod)

    let droop = mood == .error || mood == .sleeping ? 13.0 : 0, up: Float = mood == .listening ? 4 : 0
    bones = [head] + [(-1, stance.ears.width - droop), (1, stance.ears.height + droop)].map { side, bend in
      head * Self.move(side * 24, 24 + up, 0) * Self.turn(z: Float(-bend * .pi / 180)) * Self.move(-side * 24, -24, 0)
    }

    for (index, paw) in (stance.paws ?? []).enumerated() {
      let at = Self.front(Float(paw.x), Float(paw.y), out: 5)
      let wave = act?.trick == .wave && index == 1 ? Self.smooth((92 - Float(paw.y)) / 48) : 0
      beads.append((.paw, feet * Self.move(at.x, at.y + r, max(at.z, 12 + wave * 25) + dance * (index == 0 ? 9 : -9))
        * Self.turn(x: -0.45 * wave) * Self.turn(y: 0.5 * dance) * Self.turn(z: -0.65 * wave * Float(sin(part * 7 * .pi))) * Self.size(13, 12.5, 9)))
    }
    for paw in beads {
      for side: Float in [-1, 1] { beads.append((.toe, paw.at * Self.move(side * 0.3, 0.42, 0.84) * Self.turn(x: -0.45) * Self.size(0.055, 0.34, 0.06))) }
    }

    let lids = Float(pose.lids)
    var lights: [simd_float4x4] = []
    for (x, kind) in [(Float(45), mood.eyes), (75, mood.rightEye)] {
      guard let eye = Self.eyes[kind] else { continue }
      let at = Self.front(x + Float(pose.eyes.dx), eye.y + Float(pose.eyes.dy), out: -0.6)
      let z = normalize(SIMD3(at.x, at.y * 0.6, at.z)), side = normalize(cross(SIMD3(0, 1, 0), z)), top = cross(z, side)
      let place = head * simd_float4x4(SIMD4(side, 0), SIMD4(top, 0), SIMD4(z, 0), SIMD4(at, 1)) * Self.size(1, lids, 1)
      beads.append((.eye, place * Self.size(eye.half.x, eye.half.y, 3.4)))
      guard lids > 0.5 else { continue }
      for lit in eye.lit {
        let out = 3.4 * max(1 - pow(lit.x / eye.half.x, 2) - pow(lit.y / eye.half.y, 2), 0.1).squareRoot() + 0.1
        lights.append(place * Self.move(lit.x, lit.y, out) * Self.size(lit.z, lit.z, 0.5))
      }
    }
    beads += lights.map { (.lit, $0) }
  }

  /// The round eyes, as real beads: their middle (y down), half their size, and the lights in them (from the middle, y up, and how big).
  /// Every other kind is painted on.
  private static let eyes: [PetMood.Eyes: (y: Float, half: SIMD2<Float>, lit: [SIMD3<Float>])] = [
    .open: (62, [6.2, 8.6], [[2, 3.6, 2.1]]),
    .wide: (61, [7.6, 10], [[2.4, 4, 2.7], [-2.4, -4, 1.2]]),
    .huge: (60, [9, 11.6], [[2.8, 4.5, 3.2], [-3, -5, 1.5]]),
  ]

  /// Where a point of the drawing is on the ball's front.
  private static func front(_ x: Float, _ y: Float, out: Float) -> SIMD3<Float> {
    let a = x - 60, b = 66 - y, l = a * a + b * b
    return l < radius * radius ? SIMD3(a, b, (radius * radius - l).squareRoot()) * (1 + out / radius) : SIMD3(a, b, out)
  }

  private static func smooth(_ p: Float) -> Float { let t = min(max(p, 0), 1); return t * t * (3 - 2 * t) }
  static func move(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 { simd_float4x4([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [x, y, z, 1]) }
  static func size(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 { simd_float4x4(diagonal: [x, y, z, 1]) }
  static func turn(x a: Float) -> simd_float4x4 { simd_float4x4([1, 0, 0, 0], [0, cos(a), sin(a), 0], [0, -sin(a), cos(a), 0], [0, 0, 0, 1]) }
  static func turn(y a: Float) -> simd_float4x4 { simd_float4x4([cos(a), 0, -sin(a), 0], [0, 1, 0, 0], [sin(a), 0, cos(a), 0], [0, 0, 0, 1]) }
  static func turn(z a: Float) -> simd_float4x4 { simd_float4x4([cos(a), sin(a), 0, 0], [-sin(a), cos(a), 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]) }
}
