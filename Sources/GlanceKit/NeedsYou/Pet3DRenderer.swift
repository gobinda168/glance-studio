import CoreGraphics
import GlanceCore
import ImageIO
import Metal
import simd

/// One moment of the 3D pet, for `Pet3DRenderer`.
public struct PetPicture {
  public var mood = PetMood.idle
  public var pose = PetPose()
  public var stance = PetStance()
  public var act: (trick: PetTrick, part: Double)?
  /// −1…1 each way, y down.
  public var look = CGVector.zero
  public var lips: CGSize?
  /// How far it is on its way to the dragon.
  public var gear = PetGear(at: 0)
  /// The dragon, or as much as there is of it yet. The ball is then its head, or gone.
  public var dragon: PetDragonPose?
  /// 0xRRGGBB, for the dragon's stones and sparks.
  public var glow = 0xE8643C
  /// Sparks go up round it.
  public var embers = false

  public init() {}
}

/// Draws the 3D pet with Metal (spec 2026-12-24-pet-3d-design.md; the shaders are the app's Pet3D.metal). One at a time: a picture
/// asked for while the last one is still being drawn is left out. Let go of it and everything it holds goes.
@MainActor public final class Pet3DRenderer {
  /// As Pet3D.metal has them.
  private struct Scene {
    var view = simd_float4x4(), sun = simd_float4x4(), eye = SIMD4<Float>()
    var way = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>()), light = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
    var soft = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
    var skin = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>()), halo = SIMD4<Float>(), about = SIMD4<Float>(), ground = SIMD4<Float>()
    var room: Float = 0.42, markings: Float = 1, cracks: Float = 0, tone: Float = 0
    var bridge: Float = 0, skull: Float = 0, breath: Float = 0, picture: Float = 0
  }
  private struct Bead { var at: simd_float4x4, color, finish: SIMD4<Float> }

  nonisolated public static let format = MTLPixelFormat.bgra8Unorm
  public let device: MTLDevice
  private let queue: MTLCommandQueue
  private let bodyLook, beadLook, haloLook, bodyShadow, beadShadow: MTLRenderPipelineState
  private let deep, flat: MTLDepthStencilState
  private let library: MTLLibrary
  private var dragon: Pet3DDragon?
  private var shapes: PetShapes
  private let numbers: MTLBuffer
  private let room, dark, face: MTLTexture
  private var cracks: MTLTexture?, smooth: MTLTexture?, depth: MTLTexture?
  private var scene = Scene(), painted: PetFace?, cracked: [Double] = []
  private var last: MTLCommandBuffer?
  /// Asked for, not told: a handler would wake two threads after every picture.
  public var isDrawing: Bool { last.map { $0.status.rawValue < MTLCommandBufferStatus.completed.rawValue } ?? false }

  public struct NoMetal: Error { public init() {} }

  public init(shapes: PetShapes, library: MTLLibrary, device: MTLDevice) throws {
    guard let queue = device.makeCommandQueue(), let numbers = shapes.data.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
    else { throw NoMetal() }
    (self.shapes, self.device, self.queue, self.numbers, self.library) = (shapes, device, queue, numbers, library)
    func depths(_ compare: MTLCompareFunction, writes: Bool) throws -> MTLDepthStencilState {
      let d = MTLDepthStencilDescriptor()
      d.depthCompareFunction = compare
      d.isDepthWriteEnabled = writes
      guard let state = device.makeDepthStencilState(descriptor: d) else { throw NoMetal() }
      return state
    }
    func texture(_ format: MTLPixelFormat, _ width: Int, _ height: Int, mips: Bool, _ usage: MTLTextureUsage, _ storage: MTLStorageMode) throws -> MTLTexture {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: mips)
      (d.usage, d.storageMode) = (usage, storage)
      guard let texture = device.makeTexture(descriptor: d) else { throw NoMetal() }
      return texture
    }
    bodyLook = try library.look("petBody", "petSkin")
    beadLook = try library.look("petBead", "petBeadSkin")
    haloLook = try library.look("petHalo", "petHaloLight")
    bodyShadow = try library.shadow("petBodyShadow")
    beadShadow = try library.shadow("petBeadShadow")
    deep = try depths(.less, writes: true)
    flat = try depths(.always, writes: false)
    dark = try texture(.depth16Unorm, 1024, 1024, mips: false, [.renderTarget, .shaderRead], .private)
    face = try texture(.bgra8Unorm_srgb, PetFace.side, PetFace.side, mips: true, .shaderRead, .shared)
    let cube = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: shapes.room.side, mipmapped: true)
    (cube.mipmapLevelCount, cube.storageMode) = (shapes.room.levels, .shared)
    guard let room = device.makeTexture(descriptor: cube) else { throw NoMetal() }
    self.room = room
    shapes.data.withUnsafeBytes {
      var from = $0.baseAddress! + shapes.room.at
      for level in 0..<shapes.room.levels {
        let side = shapes.room.side >> level, bytes = shapes.room.bytes(level)
        for face in 0..<6 {
          room.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: level, slice: face, withBytes: from, bytesPerRow: side * 8, bytesPerImage: bytes)
          from += bytes
        }
      }
    }
    light()
    self.shapes.data = Data() // the graphics chip has its own copy
  }

  /// What the dragon is drawn with, for as long as there is one; nil lets go of it.
  public func setDragon(_ shapes: PetDragonShapes?) throws { dragon = try shapes.map { try Pet3DDragon($0, library: library, queue: queue) } }

  /// The prototype's stage: light from the upper left, warm from behind, seen from far off.
  private func light() {
    let ways: [SIMD3<Float>] = [[-110, 210, 230], [160, 110, -170], [170, 20, 160]].map(normalize)
    scene.eye = [0, 0, 1500, 1]
    scene.way = (SIMD4(ways[0], 0), SIMD4(ways[1], 0), SIMD4(ways[2], 0))
    withUnsafeMutableBytes(of: &scene.soft) { raw in
      let soft = raw.bindMemory(to: SIMD4<Float>.self)
      for (i, c) in shapes.room.soft.enumerated() { soft[i] = [c[0], c[1], c[2], 0] }
    }
    let z = ways[0], x = normalize(cross([0, 1, 0], z)), y = cross(z, x), reach: Float = 190, deep: Float = 600
    scene.sun = simd_float4x4([x.x / reach, y.x / reach, -z.x / deep, 0], [x.y / reach, y.y / reach, -z.y / deep, 0],
                              [x.z / reach, y.z / reach, -z.z / deep, 0], [0, 0, 0.5, 1])
  }

  /// Draws it in the middle of `target`, which is `field` of the pet's units wide. `then` with the commands before they go, to show the
  /// picture. False when the last one is still on its way.
  @discardableResult
  public func draw(_ picture: PetPicture, to target: MTLTexture, field: Double, then: (MTLCommandBuffer) -> Void = { _ in }) -> Bool {
    guard !isDrawing, let commands = queue.makeCommandBuffer(), prepare(target) else { return false }
    let beast = dragon == nil ? nil : picture.dragon, gear = picture.gear, stands = beast.map { PetDragonRig($0, stance: picture.stance, trick: picture.act?.trick) }
    let rig = stands.map { PetRig(picture.mood, pose: picture.pose, stance: PetStance(ears: picture.stance.ears), in: $0.ball, morph: gear.morph) }
      ?? PetRig(picture.mood, pose: picture.pose, stance: picture.stance, act: picture.act, look: picture.look)
    let hasBall = beast == nil || gear.morph < 1
    let skin = picture.mood.skin.map(Self.linear)
    if hasBall { paint(picture, commands) }

    // One unit is one of the pet's in the plane it stands in.
    let far: Float = 2600, near: Float = 600, s = scene.eye.z / Float(field / 2)
    scene.view = simd_float4x4([s, 0, 0, 0], [0, s, 0, 0], [0, 0, far / (near - far), -1], [0, 0, near * far / (near - far), 0])
      * simd_float4x4([1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, -scene.eye.z, 1])
    scene.skin = (skin[0], skin[1], skin[2])
    scene.halo = SIMD4(Self.plain(picture.mood.glow), picture.mood == .sleeping ? 0.1 : 0.26)
    scene.about = [Float(picture.stance.x), Float(picture.stance.y) - 6, Float(picture.pose.ring ?? -1), Float(field / 2)]
    let tone = Float(gear.light), power = 2.1 + 0.15 * tone
    scene.light = (Self.linear(0xFFF0DC) * power, Self.linear(0xFF8A4A) * power * 0.8, Self.linear(0xFFD9C4) * power * 0.2)
    (scene.tone, scene.room) = (tone, 0.42 - 0.1 * tone)
    (scene.bridge, scene.skull, scene.markings) = gear.moulds
    if let beast { (scene.ground, scene.breath, scene.picture) = Pet3DDragon.dress(beast, picture.stance) }
    scene.cracks = cracks == nil ? 0 : 1

    var bones = rig.bones, beads = rig.beads.map { bead(bead: $0, skin) }, scene = scene
    let paws = rig.beads.count { $0.kind == .paw }
    func bind(_ e: MTLRenderCommandEncoder) {
      e.setVertexBytes(&scene, length: MemoryLayout<Scene>.stride, index: 1)
      e.setFrontFacing(.counterClockwise)
    }
    func body(_ e: MTLRenderCommandEncoder) {
      e.setVertexBuffer(numbers, offset: shapes.body.at, index: 0)
      e.setVertexBytes(&bones, length: MemoryLayout<simd_float4x4>.stride * bones.count, index: 2)
      e.drawIndexedPrimitives(type: .triangle, indexCount: shapes.body.indices, indexType: .uint32, indexBuffer: numbers, indexBufferOffset: shapes.body.indexAt)
    }
    func round(_ e: MTLRenderCommandEncoder, _ count: Int) {
      guard count > 0 else { return }
      e.setVertexBuffer(numbers, offset: shapes.bead.at, index: 0)
      e.setVertexBytes(&beads, length: MemoryLayout<Bead>.stride * count, index: 2)
      e.drawIndexedPrimitives(type: .triangle, indexCount: shapes.bead.indices, indexType: .uint32, indexBuffer: numbers, indexBufferOffset: shapes.bead.indexAt,
                              instanceCount: count)
    }

    let below = MTLRenderPassDescriptor()
    below.depthAttachment.texture = dark
    below.depthAttachment.loadAction = .clear
    below.depthAttachment.storeAction = .store
    let above = MTLRenderPassDescriptor()
    above.colorAttachments[0].texture = smooth
    above.colorAttachments[0].resolveTexture = target
    above.colorAttachments[0].loadAction = .clear
    above.colorAttachments[0].storeAction = .multisampleResolve
    above.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    above.depthAttachment.texture = depth
    above.depthAttachment.loadAction = .clear
    above.depthAttachment.storeAction = .dontCare
    guard let e = commands.makeRenderCommandEncoder(descriptor: below) else { return false }
    bind(e)
    e.setDepthStencilState(deep)
    e.setDepthBias(1, slopeScale: 2, clamp: 0)
    if hasBall {
      e.setRenderPipelineState(bodyShadow)
      body(e)
      e.setRenderPipelineState(beadShadow)
      round(e, paws)
    }
    if let dragon, let stands { dragon.shade(stands, e) }
    e.endEncoding()
    guard let e = commands.makeRenderCommandEncoder(descriptor: above) else { return false }
    bind(e)
    e.setFragmentBytes(&scene, length: MemoryLayout<Scene>.stride, index: 1)
    for (index, texture) in [room, dark, face, cracks ?? face].enumerated() { e.setFragmentTexture(texture, index: index) }
    e.setRenderPipelineState(stands == nil ? haloLook : dragon!.ground)
    e.setDepthStencilState(flat)
    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    e.setDepthStencilState(deep)
    e.setCullMode(.back)
    if hasBall {
      e.setRenderPipelineState(bodyLook)
      body(e)
      e.setRenderPipelineState(beadLook)
      round(e, beads.count)
    }
    if let dragon, let beast, let stands {
      dragon.draw(beast, stands, glow: picture.glow, e)
      if picture.embers {
        e.setDepthStencilState(flat)
        dragon.sparks(beast.time, glow: picture.glow, e)
      }
    }
    e.endEncoding()
    then(commands)
    commands.commit()
    last = commands
    return true
  }

  private func bead(bead: (kind: PetRig.Bead, at: simd_float4x4), _ skin: [SIMD4<Float>]) -> Bead {
    switch bead.kind {
    case .paw: Bead(at: bead.at, color: SIMD4(mix(skin[1], skin[0], t: 0.15).xyz, 0), finish: [0.45, 0.5, 0.3, 1])
    case .toe: Bead(at: bead.at, color: SIMD4(skin[2].xyz, 0), finish: [0.8, 0, 0, 0])
    case .eye: Bead(at: bead.at, color: SIMD4(Self.linear(0x1D0A05).xyz, 0), finish: [0.08, 1, 0.03, 0])
    case .lit: Bead(at: bead.at, color: [1, 1, 1, 1], finish: .zero)
    }
  }

  /// The pictures laid over it, painted again only when they changed.
  private func paint(_ picture: PetPicture, _ commands: MTLCommandBuffer) {
    let next = PetFace(mood: picture.mood, talk: picture.mood.mouth == nil ? picture.pose.talk : .zero, lips: picture.lips)
    var fresh: [MTLTexture] = []
    if next != painted {
      painted = next
      Self.paint(face, next.paint)
      fresh.append(face)
    }
    if picture.gear.p <= 0 || picture.gear.moulds.2 <= 0 {
      cracks = nil
      cracked = []
    } else if picture.gear.cracks != cracked {
      let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: PetFace.side, height: PetFace.side, mipmapped: true)
      d.storageMode = .shared
      if cracks == nil { cracks = device.makeTexture(descriptor: d) }
      if let cracks {
        cracked = picture.gear.cracks
        Self.paint(cracks) { PetFace.paint(cracks: picture.gear.cracks, $0) }
        fresh.append(cracks)
      }
    }
    guard !fresh.isEmpty, let blit = commands.makeBlitCommandEncoder() else { return }
    fresh.forEach(blit.generateMipmaps)
    blit.endEncoding()
  }

  private static func paint(_ texture: MTLTexture, _ paint: (CGContext) -> Void) {
    let side = PetFace.side
    guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let bytes = c.data else { return }
    c.translateBy(x: 0, y: CGFloat(side))
    c.scaleBy(x: CGFloat(side) / 120, y: -CGFloat(side) / 120)
    c.translateBy(x: 0, y: -6)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    paint(c)
    texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: bytes, bytesPerRow: side * 4)
  }

  /// The sheets the edges are smoothed on. They live in the graphics chip's own tiles and take no memory.
  private func prepare(_ target: MTLTexture) -> Bool {
    guard smooth?.width != target.width || smooth?.height != target.height else { return true }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: target.width, height: target.height, mipmapped: false)
    (d.textureType, d.sampleCount, d.usage, d.storageMode) = (.type2DMultisample, 4, .renderTarget, .memoryless)
    smooth = device.makeTexture(descriptor: d)
    d.pixelFormat = .depth32Float
    depth = device.makeTexture(descriptor: d)
    return smooth != nil && depth != nil
  }

  fileprivate static func plain(_ hex: Int) -> SIMD3<Float> { SIMD3(Float(hex >> 16), Float(hex >> 8 & 0xFF), Float(hex & 0xFF)) / 255 }
  fileprivate static func linear(_ hex: Int) -> SIMD4<Float> {
    let c = plain(hex)
    return SIMD4(SIMD3((0..<3).map { c[$0] <= 0.04045 ? c[$0] / 12.92 : pow((c[$0] + 0.055) / 1.055, 2.4) }), 0)
  }
}

private extension SIMD4<Float> {
  var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

private extension PetGear {
  /// The ball's skin on its way to the head, there, and how much of its face is left on it.
  var moulds: (Float, Float, Float) {
    func step(_ a: Double, _ b: Double) -> Float { let t = Float(min(max((morph - a) / (b - a), 0), 1)); return t * t * (3 - 2 * t) }
    let there = step(0.37, 1)
    return (step(0, 0.62) * (1 - there), there, 1 - step(0.395, 0.495))
  }
}

private extension MTLLibrary {
  func look(_ vertex: String, _ fragment: String, blends: Bool = false) throws -> MTLRenderPipelineState {
    let d = MTLRenderPipelineDescriptor(), color = d.colorAttachments[0]!
    d.vertexFunction = makeFunction(name: vertex)
    d.fragmentFunction = makeFunction(name: fragment)
    color.pixelFormat = Pet3DRenderer.format
    if blends {
      color.isBlendingEnabled = true
      (color.sourceRGBBlendFactor, color.destinationRGBBlendFactor) = (.one, .oneMinusSourceAlpha)
      (color.sourceAlphaBlendFactor, color.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
    }
    d.depthAttachmentPixelFormat = .depth32Float
    d.rasterSampleCount = 4
    return try device.makeRenderPipelineState(descriptor: d)
  }

  func shadow(_ vertex: String) throws -> MTLRenderPipelineState {
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = makeFunction(name: vertex)
    d.depthAttachmentPixelFormat = .depth16Unorm
    return try device.makeRenderPipelineState(descriptor: d)
  }
}

/// The dragon's part of `Pet3DRenderer`: about 8 MB, there only while there is one.
@MainActor private final class Pet3DDragon {
  /// As Pet3D.metal has it.
  private struct Wing {
    var frame: simd_float4x4, elbow, wrist, hem: SIMD4<Float>
    var bows, tips: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)

    init(_ wing: PetDragonRig.Wing, open: Double) {
      func four(_ v: [SIMD3<Float>]) -> (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) { (SIMD4(v[0], 0), SIMD4(v[1], 0), SIMD4(v[2], 0), SIMD4(v[3], 0)) }
      (frame, elbow, wrist, hem) = (wing.frame, SIMD4(wing.elbow, Float(open)), SIMD4(wing.wrist, 0), SIMD4(wing.hem, 0))
      (bows, tips) = (four(wing.bows), four(wing.tips))
    }
  }

  let ground: MTLRenderPipelineState
  private let hide, solid, eye, sail, rib, ember, shadow, sailShadow, ribShadow: MTLRenderPipelineState
  private var shapes: PetDragonShapes
  private let numbers: MTLBuffer, eyes, skin: MTLTexture

  init(_ shapes: PetDragonShapes, library: MTLLibrary, queue: MTLCommandQueue) throws {
    guard let numbers = shapes.data.withUnsafeBytes({ library.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }) else { throw Pet3DRenderer.NoMetal() }
    (self.shapes, self.numbers) = (shapes, numbers)
    ground = try library.look("petHalo", "petGround")
    hide = try library.look("petDragon", "petHide")
    solid = try library.look("petDragon", "petSolid")
    eye = try library.look("petDragon", "petEye")
    sail = try library.look("petSail", "petSailSkin")
    rib = try library.look("petRib", "petSolid")
    ember = try library.look("petEmber", "petEmberLight", blends: true)
    shadow = try library.shadow("petDragonShadow")
    sailShadow = try library.shadow("petSailShadow")
    ribShadow = try library.shadow("petRibShadow")
    eyes = try Self.picture(shapes, shapes.pictures.eyes, layers: 6, library.device)
    skin = try Self.picture(shapes, shapes.pictures.wing, layers: 1, library.device)
    guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { throw Pet3DRenderer.NoMetal() }
    [eyes, skin].forEach(blit.generateMipmaps)
    blit.endEncoding()
    commands.commit()
    self.shapes.data = Data()
  }

  /// A baked PNG; more than one layer are pictures under each other.
  private static func picture(_ shapes: PetDragonShapes, _ picture: PetDragonShapes.Picture, layers: Int, _ device: MTLDevice) throws -> MTLTexture {
    let file = shapes.data.subdata(in: picture.at..<picture.at + picture.bytes)
    guard let source = CGImageSourceCreateWithData(file as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.height % layers == 0,
          let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let bytes = c.data else { throw Pet3DRenderer.NoMetal() }
    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let side = image.height / layers, d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: image.width, height: side, mipmapped: true)
    if layers > 1 { (d.textureType, d.arrayLength) = (.type2DArray, layers) }
    d.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: d) else { throw Pet3DRenderer.NoMetal() }
    for layer in 0..<layers {
      texture.replace(region: MTLRegionMake2D(0, 0, image.width, side), mipmapLevel: 0, slice: layer, withBytes: bytes + layer * side * image.width * 4,
                      bytesPerRow: image.width * 4, bytesPerImage: side * image.width * 4)
    }
    return texture
  }

  /// The parts of the scene that are the dragon's: its shadow on the ground, smaller and fainter the higher it is; its chest; its eyes.
  static func dress(_ pose: PetDragonPose, _ stance: PetStance) -> (ground: SIMD4<Float>, breath: Float, eyes: Float) {
    let up = max(0, Float(stance.y)), rise = Float(pose.gear.rise)
    return ([Float(stance.x), -50, max(76 * rise * (1 - 0.34 * min(up / 120, 1)), 1), rise * (1 - 0.9 * min(up / 106, 1))],
            0.55 * Float(sin(pose.time * 1.5)), Float(pose.picture.rawValue))
  }

  private func places(_ rig: PetDragonRig, _ e: MTLRenderCommandEncoder, headShows: Bool = true) {
    var places = rig.places
    if !headShows { for i in 30..<39 { places[i] = simd_float4x4() } }
    e.setVertexBuffer(numbers, offset: shapes.at, index: 0)
    e.setVertexBytes(&places, length: MemoryLayout<simd_float4x4>.stride * places.count, index: 2)
  }

  private func part(_ part: PetDragonShapes.Part, _ e: MTLRenderCommandEncoder) {
    e.drawIndexedPrimitives(type: .triangle, indexCount: part.indices, indexType: .uint32, indexBuffer: numbers, indexBufferOffset: part.indexAt)
  }

  /// Both wings' sails, then their ribs.
  private func wings(_ rig: PetDragonRig, open: Double, sails: MTLRenderPipelineState, ribs: MTLRenderPipelineState, _ e: MTLRenderCommandEncoder) {
    var wings = rig.wings.compactMap { $0.map { Wing($0, open: open) } }
    guard !wings.isEmpty else { return }
    e.setVertexBytes(&wings, length: MemoryLayout<Wing>.stride * wings.count, index: 2)
    for (look, sheet, count) in [(sails, shapes.web, wings.count), (ribs, shapes.rib, 4 * wings.count)] {
      e.setRenderPipelineState(look)
      e.drawIndexedPrimitives(type: .triangle, indexCount: sheet.indices, indexType: .uint32, indexBuffer: numbers, indexBufferOffset: sheet.indexAt, instanceCount: count)
    }
  }

  func shade(_ rig: PetDragonRig, _ e: MTLRenderCommandEncoder) {
    places(rig, e)
    e.setRenderPipelineState(shadow)
    part(shapes.hide, e)
    part(shapes.solid, e)
    wings(rig, open: 0.9, sails: sailShadow, ribs: ribShadow, e)
  }

  func draw(_ pose: PetDragonPose, _ rig: PetDragonRig, glow: Int, _ e: MTLRenderCommandEncoder) {
    let isPlain = glow == 0xE8643C || glow == 0xFF6A2B, pulse = 0.6 + 0.22 * Float(sin(pose.time * 1.5))
    var kinds = shapes.materials.map { SIMD4<Float>($0[0], $0[1], $0[2], $0[3]) }, all: [SIMD4<Float>] = []
    var glows = shapes.materials.map { SIMD4<Float>($0[8], $0[9], $0[10], 0) }
    kinds[shapes.gem] = Pet3DRenderer.linear(isPlain ? 0x12D5E6 : glow)
    glows[shapes.gem] = Pet3DRenderer.linear(isPlain ? 0x017C83 : glow) * pulse
    kinds[shapes.glow] = Pet3DRenderer.linear(isPlain ? 0xFFDA6D : glow) + [0, 0, 0, 1]
    if pose.gear.fires { glows[shapes.mouth] = Pet3DRenderer.linear(0xFF7018) * 2.5 }
    for (i, m) in shapes.materials.enumerated() { all += [kinds[i], [m[4], m[5], m[6], m[7]], glows[i]] }
    var gem = UInt32(shapes.gem), horn = UInt32(shapes.horn)
    e.setFragmentBytes(&all, length: MemoryLayout<SIMD4<Float>>.stride * all.count, index: 3)
    e.setFragmentBytes(&gem, length: 4, index: 4)
    e.setVertexBytes(&horn, length: 4, index: 5)
    e.setFragmentTexture(eyes, index: 2)
    e.setFragmentTexture(skin, index: 3)

    places(rig, e, headShows: pose.gear.morph > 0.05)
    e.setCullMode(.back)
    e.setRenderPipelineState(hide)
    part(shapes.hide, e)
    e.setRenderPipelineState(eye)
    part(shapes.eyes, e)
    e.setCullMode(.none) // thin things have two sides
    e.setRenderPipelineState(solid)
    part(shapes.solid, e)
    part(shapes.small, e)
    wings(rig, open: pose.wings, sails: sail, ribs: rib, e)
  }

  func sparks(_ time: Double, glow: Int, _ e: MTLRenderCommandEncoder) {
    var sparks: [SIMD4<Float>] = PetEmbers.at(time).enumerated().flatMap { i, spark -> [SIMD4<Float>] in
      [[Float(spark.place.x) - 60, 60 - Float(spark.place.y), Float(spark.radius), Float(spark.shown)], SIMD4(Pet3DRenderer.plain(i % 3 == 0 ? glow : 0xFFB24A), 1)]
    }
    e.setCullMode(.none)
    e.setRenderPipelineState(ember)
    e.setVertexBytes(&sparks, length: MemoryLayout<SIMD4<Float>>.stride * sparks.count, index: 2)
    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sparks.count / 2)
  }
}
