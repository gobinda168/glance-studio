import Foundation
import simd
import Testing
@testable import GlanceCore

/// The 3D pet's sums against the prototype's own numbers (design-system/glance/pet-3d/rig.json, written by bake.mjs there).
@Suite struct PetRigTests {
  struct Moment: Decodable, Sendable, CustomTestStringConvertible {
    struct Stance: Decodable { let x, y, rot, sx, sy, turn: Double; let ears: [Double]; let paws: [[Double]]? }
    struct Eye: Decodable { let bead: [Float]; let lit: [[Float]] }
    let name, face: String
    let trick: String?
    let phase, t: Double
    let look: [Double]
    let stance: Stance
    let bones, paws: [[Float]]
    let eyes: [Eye]
    var testDescription: String { name }
  }

  static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardized
  static let moments = try! JSONDecoder().decode([Moment].self, from: Data(contentsOf: root.appendingPathComponent("design-system/glance/pet-3d/rig.json")))

  /// The biggest difference between two places, in the pet's own units.
  private func apart(_ m: simd_float4x4, _ numbers: [Float]) -> Float {
    (0..<16).map { abs(m[$0 / 4][$0 % 4] - numbers[$0]) }.max()!
  }

  @Test(arguments: moments) func itStandsAsInThePrototype(_ moment: Moment) throws {
    let mood = try #require(PetMood(rawValue: moment.face)), s = moment.stance
    var pose = PetPose(mood, at: moment.t)
    if mood == .reading { pose.eyes = .zero } // the prototype starts that swing in its middle
    let act = moment.trick.map { (PetTrick(rawValue: $0) ?? .peekaboo, moment.phase) }
    let rig = PetRig(mood, pose: pose, stance: PetStance(x: s.x, y: s.y, tilt: s.rot, scale: CGSize(width: s.sx, height: s.sy), turn: s.turn,
                                                         ears: CGSize(width: s.ears[0], height: s.ears[1]), paws: s.paws?.map { CGPoint(x: $0[0], y: $0[1]) }),
                     act: act, look: CGVector(dx: moment.look[0], dy: moment.look[1]))
    for (bone, numbers) in zip(rig.bones, moment.bones) { #expect(apart(bone, numbers) < 0.02) }
    let beads = { (kind: PetRig.Bead) in rig.beads.filter { $0.kind == kind }.map(\.at) }
    #expect(beads(.eye).count == moment.eyes.count && beads(.paw).count == moment.paws.count && beads(.toe).count == 2 * moment.paws.count)
    for (eye, numbers) in zip(beads(.eye), moment.eyes) { #expect(apart(eye, numbers.bead) < 0.02) }
    let lit = moment.eyes.flatMap(\.lit)
    #expect(beads(.lit).count == lit.count)
    for (light, numbers) in zip(beads(.lit), lit) { #expect(apart(light, numbers) < 0.02) }
    for (paw, numbers) in zip(beads(.paw), moment.paws) { #expect(apart(paw, numbers) < 0.02) }
  }
}

@Suite struct PetShapesTests {
  private static let file = try! Data(contentsOf: PetRigTests.root.appendingPathComponent("Web/pet-3d/ball.pet"))

  @Test func theShippedFileIsWhole() throws {
    let shapes = try PetShapes(Self.file)
    #expect(shapes.body.vertices > 5000 && shapes.bead.indices > 1000 && shapes.room.soft.count == 9)
    let tip = shapes.numbers(shapes.body).max { $0[1] < $1[1] }
    #expect(tip.map { (40...58).contains($0[1]) } == true) // the tip of an ear
  }

  /// Cut off anywhere, or something else altogether: it says no, and never reads past the end.
  @Test(arguments: [0, 3, 7, 200, 5000, file.count - 1]) func aBrokenFileSaysNo(_ length: Int) {
    #expect(throws: PetShapes.Broken.self) { try PetShapes(Self.file.prefix(length)) }
  }

  @Test func anIndexPastTheVerticesSaysNo() throws {
    let shapes = try PetShapes(Self.file)
    var file = Self.file
    let first = file.count - shapes.data.count + shapes.body.indexAt
    file.replaceSubrange(first..<first + 4, with: [0xFF, 0xFF, 0xFF, 0x7F])
    #expect(throws: PetShapes.Broken.self) { try PetShapes(file) }
  }
}
