import AppKit
import GlanceCore
import Metal
import Testing
@testable import GlanceKit

/// The 3D pet drawn off screen, with the app's own shader.
@MainActor struct Pet3DTests {
  private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..").standardized

  private static func renderer() throws -> Pet3DRenderer {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let source = try String(contentsOf: root.appendingPathComponent("terminal/macos/Sources/Features/Glance/NeedsYou/Pet3D.metal"), encoding: .utf8)
    return try Pet3DRenderer(shapes: PetShapes(Data(contentsOf: root.appendingPathComponent("Web/pet-3d/ball.pet"))),
                             library: device.makeLibrary(source: source, options: nil), device: device)
  }

  /// `side` pixels square, blue first. 440 units wide, as the prototype's pictures.
  private static func draw(_ picture: PetPicture, with renderer: Pet3DRenderer, side: Int = 440) async throws -> [UInt8] {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Pet3DRenderer.format, width: side, height: side, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    let texture = try #require(renderer.device.makeTexture(descriptor: d))
    await withCheckedContinuation { done in
      let drew = renderer.draw(picture, to: texture, field: 440) { $0.addCompletedHandler { _ in DispatchQueue.main.async { done.resume() } } }
      if !drew { done.resume() }
    }
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    texture.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
    return pixels
  }

  /// At a place on the pet's own square, y down.
  private static func color(_ pixels: [UInt8], _ x: Int, _ y: Int) -> (red: Int, green: Int, blue: Int, alpha: Int) {
    let at = ((y + 160) * 440 + x + 160) * 4
    return (Int(pixels[at + 2]), Int(pixels[at + 1]), Int(pixels[at]), Int(pixels[at + 3]))
  }

  @Test func itIsACoralBallOnNothing() async throws {
    let renderer = try Self.renderer(), pixels = try await Self.draw(PetPicture(), with: renderer)
    let cheek = Self.color(pixels, 60, 70), eye = Self.color(pixels, 43, 66), corner = Self.color(pixels, -150, -150)
    #expect(cheek.red > 180 && cheek.red > 2 * cheek.blue && cheek.alpha == 255)
    #expect(eye.red < 70 && eye.alpha == 255)
    #expect(corner.alpha == 0 && corner.red == 0)
  }

  @Test func itTakesTheColourOfWhatItDoes() async throws {
    let renderer = try Self.renderer()
    var picture = PetPicture()
    picture.mood = .thinking
    let teal = Self.color(try await Self.draw(picture, with: renderer), 60, 95)
    #expect(teal.green > teal.red + 40)
    // And back: the face is painted again.
    let coral = Self.color(try await Self.draw(PetPicture(), with: renderer), 60, 95)
    #expect(coral.red > coral.green + 60)
  }

  private static let dragon = Result { try PetDragonShapes(Data(contentsOf: root.appendingPathComponent("Web/pet-3d/dragon.pet"))) }

  private static func asDragon(_ mood: PetMood = .idle, gear: PetGear = PetGear(at: 1), at time: Double = 1) -> PetPicture {
    var picture = PetPicture(), ease = PetDragonEase()
    picture.mood = gear.p < 1 ? .sleeping : mood
    picture.stance = gear.stance
    picture.gear = gear
    picture.dragon = ease.pose(mood, gear: gear, stance: gear.stance, act: nil, gaze: .zero, facing: 1, mouth: nil, beats: false, jumps: true, at: time)
    return picture
  }

  @Test func itIsARedDragonWithWings() async throws {
    let renderer = try Self.renderer()
    try renderer.setDragon(Self.dragon.get())
    let pixels = try await Self.draw(Self.asDragon(.done), with: renderer) // happy, so they are open
    let belly = Self.color(pixels, 48, 78), wing = Self.color(pixels, 130, 10), under = Self.color(pixels, 60, 113), corner = Self.color(pixels, -150, -150)
    #expect(belly.red > 150 && belly.green > belly.blue && belly.alpha == 255) // the gold plates
    #expect(wing.red > 80 && wing.red > 2 * wing.green && wing.alpha == 255)
    #expect(under.alpha > 20 && under.alpha < 200) // the shadow it stands on
    #expect(corner.alpha == 0 && corner.red == 0)
  }

  /// The ball by itself again: without a dragon to draw, or while there is none yet.
  @Test func withoutItsShapesItStaysTheBall() async throws {
    let renderer = try Self.renderer(), ball = try await Self.draw(PetPicture(), with: renderer)
    var asked = Self.asDragon()
    (asked.stance, asked.gear) = (PetStance(), PetGear(at: 0))
    #expect(try await Self.draw(asked, with: renderer) == ball)
    try renderer.setDragon(Self.dragon.get())
    _ = try await Self.draw(Self.asDragon(), with: renderer)
    try renderer.setDragon(nil)
    #expect(try await Self.draw(PetPicture(), with: renderer) == ball)
  }

  /// Every moment of the change there and back can be drawn, and none of it is empty.
  @Test func theWholeChangeShows() async throws {
    let renderer = try Self.renderer()
    try renderer.setDragon(Self.dragon.get())
    for step in 0...40 {
      let gear = PetGear(at: Double(step) / 40)
      let pixels = try await Self.draw(gear.isDragon ? Self.asDragon(gear: gear) : PetPicture(), with: renderer)
      #expect(stride(from: 3, to: pixels.count, by: 4).count { pixels[$0] == 255 } > 3000, "at \(gear.p)")
    }
  }

  /// Turned off, nothing of it stays (spec, "Off").
  @Test func nothingStaysBehind() async throws {
    weak var last: Pet3DRenderer?
    for _ in 0..<20 {
      let renderer = try Self.renderer()
      try renderer.setDragon(Self.dragon.get())
      _ = try await Self.draw(Self.asDragon(), with: renderer)
      last = renderer
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(last == nil)
  }

  /// Pictures of the moments the prototype has too (bake.mjs with a folder), to look at side by side:
  /// PET_PICTURES=/some/folder swift test --filter picturesToLookAt
  @Test(.enabled(if: ProcessInfo.processInfo.environment["PET_PICTURES"] != nil)) func picturesToLookAt() async throws {
    struct Moment: Decodable {
      struct Stance: Decodable { let x, y, rot, sx, sy, turn: Double; let ears: [Double]; let paws: [[Double]]? }
      let name, face: String, trick: String?, phase, t: Double, look: [Double], stance: Stance
    }
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PET_PICTURES"]!), renderer = try Self.renderer()
    for moment in try JSONDecoder().decode([Moment].self, from: Data(contentsOf: Self.root.appendingPathComponent("design-system/glance/pet-3d/rig.json"))) {
      let s = moment.stance
      var picture = PetPicture()
      picture.mood = try #require(PetMood(rawValue: moment.face))
      picture.pose = PetPose(picture.mood, at: moment.t)
      picture.stance = PetStance(x: s.x, y: s.y, tilt: s.rot, scale: CGSize(width: s.sx, height: s.sy), turn: s.turn, ears: CGSize(width: s.ears[0], height: s.ears[1]),
                                 paws: s.paws?.map { CGPoint(x: $0[0], y: $0[1]) })
      picture.act = moment.trick.map { (PetTrick(rawValue: $0) ?? .peekaboo, moment.phase) }
      picture.look = CGVector(dx: moment.look[0], dy: moment.look[1])
      try await Self.save(picture, as: "picture-\(moment.name)", in: folder, with: renderer)
    }
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["PET_PICTURES"] != nil)) func dragonsToLookAt() async throws {
    struct Moment: Decodable {
      struct Stance: Decodable { let x, y, rot, sx, sy, turn, lying: Double; let paws: [[Double]]? }
      let name, face: String, trick: String?, p, phase, t, facing: Double, look: [Double], stance: Stance
    }
    let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PET_PICTURES"]!), renderer = try Self.renderer()
    try renderer.setDragon(Self.dragon.get())
    for m in try JSONDecoder().decode([Moment].self, from: Data(contentsOf: Self.root.appendingPathComponent("design-system/glance/pet-3d/dragon.json"))) {
      let s = m.stance, habit = m.trick.flatMap(PetHabit.init).map { (habit: $0, part: m.phase) }, gear = PetGear(at: m.p)
      let act = habit == nil ? m.trick.map { (trick: PetTrick(rawValue: $0) ?? .peekaboo, part: m.phase) } : nil
      var picture = PetPicture(), ease = PetDragonEase()
      picture.mood = try #require(PetMood(rawValue: m.face))
      picture.pose = PetPose(picture.mood, at: m.t)
      picture.stance = PetStance(x: s.x + 24 * s.lying, y: s.y, tilt: s.rot, scale: CGSize(width: s.sx, height: s.sy), turn: s.turn, paws: s.paws?.map { CGPoint(x: $0[0], y: $0[1]) })
      picture.act = act
      picture.gear = gear
      picture.dragon = ease.pose(picture.mood, gear: gear, stance: picture.stance, act: act, habit: habit, gaze: CGVector(dx: m.look[0] / m.facing, dy: m.look[1]), facing: m.facing,
                                 mouth: nil, beats: false, jumps: true, at: m.t)
      picture.glow = act != nil || m.p < 1 ? 0xFF6A2B : picture.mood.glow
      try await Self.save(picture, as: "dragon-\(m.name)", in: folder, with: renderer)
    }
  }

  private static func save(_ picture: PetPicture, as name: String, in folder: URL, with renderer: Pet3DRenderer) async throws {
    let side = 880
    var pixels = try await draw(picture, with: renderer, side: side)
    let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    let image = try #require(context?.makeImage())
    try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name.replacingOccurrences(of: " ", with: "-")).png"))
  }
}
