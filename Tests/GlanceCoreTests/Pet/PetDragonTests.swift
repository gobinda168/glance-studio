import Foundation
import simd
import Testing
@testable import GlanceCore

/// The dragon's sums against the prototype's own numbers (design-system/glance/pet-3d/dragon.json, written by bake.mjs there).
@Suite struct PetDragonTests {
  struct Moment: Decodable, Sendable, CustomTestStringConvertible {
    struct Stance: Decodable { let x, y, rot, sx, sy, turn, lying: Double; let paws: [[Double]]? }
    struct Wing: Decodable { let frame: [Float]; let middles, tips: [[Float]] }
    let name, face: String
    let trick: String?
    let p, t, phase, facing, dir: Double
    let look, gaze, mouth: [Double]
    let stance: Stance
    let how: [String: Double]
    let fire: Bool
    let fly: Double
    let places: [[Float]]
    let orb: [Float]
    let ball: [[Float]]?
    let wings: [Wing?]
    var testDescription: String { name }
    var act: (trick: PetTrick, part: Double)? { habit == nil ? trick.map { (PetTrick(rawValue: $0) ?? .peekaboo, phase) } : nil }
    var habit: (habit: PetHabit, part: Double)? { trick.flatMap(PetHabit.init).map { ($0, phase) } }
  }

  static let moments = try! JSONDecoder().decode([Moment].self, from: Data(contentsOf: PetRigTests.root.appendingPathComponent("design-system/glance/pet-3d/dragon.json")))

  private func apart(_ m: simd_float4x4, _ numbers: [Float]) -> Float { (0..<16).map { abs(m[$0 / 4][$0 % 4] - numbers[$0]) }.max()! }
  private func apart(_ a: SIMD3<Float>, _ b: [Float]) -> Float { (0..<3).map { abs(a[$0] - b[$0]) }.max()! }

  /// As the app asks for it: from its face, its trick and where the pointer is.
  static func asked(_ m: Moment) throws -> (pose: PetDragonPose, stance: PetStance) {
    let gear = PetGear(at: m.p), s = m.stance
    // The prototype lies down a little to the side of where the ball does.
    let stance = PetStance(x: s.x + 24 * s.lying, y: s.y, tilt: s.rot, scale: CGSize(width: s.sx, height: s.sy), turn: s.turn, paws: s.paws?.map { CGPoint(x: $0[0], y: $0[1]) })
    var ease = PetDragonEase()
    let pose = ease.pose(try #require(PetMood(rawValue: m.face)), gear: gear, stance: stance, act: m.act, habit: m.habit, gaze: CGVector(dx: m.look[0] / m.facing, dy: m.look[1]),
                         facing: m.facing, mouth: nil, beats: false, jumps: true, at: m.t)
    return (pose, stance)
  }

  @Test(arguments: moments) func itIsAskedForTheSame(_ m: Moment) throws {
    let pose = try Self.asked(m).pose
    let mine = ["wings": pose.wings, "flap": pose.flap, "lift": pose.lift, "nod": pose.nod, "jaw": pose.jaw, "paw": pose.paw, "hide": pose.hide, "lid": pose.lid, "wag": pose.wag,
                "twist": pose.twist, "tail": pose.tail, "pitch": pose.pitch,
                "coil": pose.coil, "knead": pose.knead, "step": pose.step]
    for (key, value) in m.how where key != "wag" || m.how["paw"]! > 0 { #expect(abs(mine[key]! - value) < 0.002, "\(key): \(mine[key]!), not \(value)") }
    #expect(abs(pose.fly - m.fly) < 1e-6)
    // What it stands like is the habit's own.
    if let (habit, part) = m.habit {
      let mine = habit.stance(at: part)
      #expect(abs(mine.x - m.stance.x) < 1e-6 && abs(mine.y - m.stance.y) < 1e-6 && abs(mine.tilt - m.stance.rot) < 1e-6)
      #expect(abs(mine.scale.width - m.stance.sx) < 1e-6 && abs(mine.scale.height - m.stance.sy) < 1e-6)
    }
    #expect(pose.gear.fires == m.fire && abs(pose.facing - m.dir) < 1e-6)
    #expect(abs(pose.look.dx - m.gaze[0] * m.dir) < 1e-6 && abs(pose.look.dy - m.gaze[1]) < 1e-6)
  }

  @Test(arguments: moments) func itStandsAsInThePrototype(_ m: Moment) throws {
    let (pose, stance) = try Self.asked(m), rig = PetDragonRig(pose, stance: stance, trick: m.act?.trick)
    #expect(rig.places.count == m.places.count && rig.places.count == PetDragonRig.count)
    for (index, (place, numbers)) in zip(rig.places, m.places).enumerated() {
      // Wings not there yet have no place at all.
      if index >= PetDragonRig.firstOfWings, m.wings[(index - PetDragonRig.firstOfWings) / 11] == nil { continue }
      #expect(apart(place, numbers) < 0.03, "place \(index)")
    }
    #expect(apart(rig.ball, m.orb) < 0.03)
    for (wing, numbers) in zip(rig.wings, m.wings) {
      guard let numbers else { #expect(wing == nil); continue }
      let wing = try #require(wing)
      #expect(apart(wing.frame, numbers.frame) < 0.03)
      for i in 0..<4 {
        #expect(apart(wing.tips[i], numbers.tips[i]) < 0.03)
        #expect(apart(wing.wrist * 0.25 + wing.bows[i] * 0.5 + wing.tips[i] * 0.25, numbers.middles[i]) < 0.03)
      }
    }
    #expect(abs(rig.mouth.x - m.mouth[0]) < 0.05 && abs(rig.mouth.y - m.mouth[1]) < 0.05)
  }

  /// The ball on its way to be the head.
  @Test(arguments: moments.filter { $0.ball != nil }) func theBallGoesWithTheNeck(_ m: Moment) throws {
    let (pose, stance) = try Self.asked(m), rig = PetDragonRig(pose, stance: stance, trick: nil)
    let ball = PetRig(.sleeping, pose: PetPose(.sleeping, at: m.t), in: rig.ball, morph: pose.gear.morph)
    for (bone, numbers) in zip(ball.bones, m.ball!) { #expect(apart(bone, numbers) < 0.03) }
  }

  /// Its look goes over softly, and never past.
  @Test func itTurnsRoundSoftly() {
    var ease = PetDragonEase(), last = 1.0
    func pose(_ facing: Double, _ time: Double) -> PetDragonPose {
      ease.pose(.idle, gear: PetGear(at: 1), stance: PetStance(), act: nil, gaze: .zero, facing: facing, mouth: nil, beats: false, jumps: false, at: time)
    }
    _ = pose(1, 0)
    for step in 1...60 {
      let now = pose(-1, Double(step) / 30).facing
      #expect(now < last && last - now < 0.6 && now >= -1)
      last = now
    }
    #expect(last < -0.99)
  }

  /// Every moment of the change, there and back, moves each part a little at a time.
  @Test(arguments: [true, false]) func theChangeHasNoJumps(_ up: Bool) {
    var last: [simd_float4x4]?, ease = PetDragonEase()
    let frames = Int(PetGear.seconds(up: up) * 60)
    for frame in 0...frames {
      let q = Double(frame) / Double(frames), gear = PetGear(at: PetGear.progress(q, up: up), up: up)
      let pose = ease.pose(PetGear.face(at: q, up: up), gear: gear, stance: gear.stance, act: nil, gaze: .zero, facing: 1, mouth: nil, beats: false, jumps: false, at: 3 + Double(frame) / 60)
      let places = Array(PetDragonRig(pose, stance: gear.stance, trick: nil).places.prefix(PetDragonRig.firstOfWings))
      if let last { for (a, b) in zip(places, last) { #expect(simd_length(a.columns.3 - b.columns.3) < 9, "at \(gear.p)") } }
      last = places
    }
  }
}

@Suite struct PetHabitTests {
  /// It is never left halfway: each begins and ends as it sits.
  @Test(arguments: PetHabit.allCases) func itBeginsAndEndsAtRest(_ habit: PetHabit) {
    for end in [0.0, 1.0] {
      let stance = habit.stance(at: end)
      #expect(abs(stance.x) + abs(stance.y) + abs(stance.tilt) + abs(stance.scale.width - 1) + abs(stance.scale.height - 1) < 1e-6)
      var pose = PetDragonPose(), rest = PetDragonPose()
      pose.wings = 0.14
      rest.wings = 0.14
      pose.follow(habit, end)
      (pose.step, rest.step) = (0, 0)
      #expect(abs(pose.wings - rest.wings) + abs(pose.lift - rest.lift) + abs(pose.nod) + abs(pose.jaw) + abs(pose.lid - 1) < 1e-6)
      #expect(abs(pose.flap) + abs(pose.twist) + abs(pose.tail) + abs(pose.coil) + abs(pose.knead) + abs(pose.fly) < 1e-6)
    }
  }

  @Test func itVariesAndKeepsTheBigOnesRare() {
    var habits = PetHabits(), last: PetHabit?, counts: [PetHabit: Int] = [:], luck = SystemRandomNumberGenerator()
    var hovered = -1e9
    for i in 0..<4000 {
      let now = Double(i) * 6
      guard let next = habits.next(at: now, luck: .random(in: 0..<1, using: &luck)) else { continue }
      #expect(next != last)
      if next == .hover {
        #expect(now - hovered > 50)
        hovered = now
      }
      last = next
      counts[next, default: 0] += 1
    }
    #expect(counts.count == PetHabit.allCases.count && counts[.swish]! > 2 * counts[.hover]!)
  }
}

@Suite struct PetDragonShapesTests {
  private static let file = try! Data(contentsOf: PetRigTests.root.appendingPathComponent("Web/pet-3d/dragon.pet"))

  @Test func theShippedFileIsWhole() throws {
    let shapes = try PetDragonShapes(Self.file)
    #expect(shapes.vertices > 50_000 && shapes.places == PetDragonRig.count && shapes.materials.count > shapes.horn)
  }

  @Test(arguments: [0, 3, 7, 200, 5000, file.count - 1]) func aBrokenFileSaysNo(_ length: Int) {
    #expect(throws: PetShapes.Broken.self) { try PetDragonShapes(Self.file.prefix(length)) }
  }

  /// A graphics chip reads what it is told to: no index and no place may lie outside.
  @Test func whatPointsOutsideSaysNo() throws {
    let shapes = try PetDragonShapes(Self.file), start = Self.file.count - shapes.data.count
    var file = Self.file
    file.replaceSubrange(start + shapes.hide.indexAt..<start + shapes.hide.indexAt + 4, with: [0xFF, 0xFF, 0xFF, 0x7F])
    #expect(throws: PetShapes.Broken.self) { try PetDragonShapes(file) }
    file = Self.file
    file[start + shapes.at + 44] = 200 // the first vertex's place
    #expect(throws: PetShapes.Broken.self) { try PetDragonShapes(file) }
    file = Self.file
    file[start + shapes.at + 19] = 0x40 // and its material
    #expect(throws: PetShapes.Broken.self) { try PetDragonShapes(file) }
  }
}
