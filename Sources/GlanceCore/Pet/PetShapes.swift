import Foundation

/// The 3D pet's shapes and the light of the room it stands in: Web/pet-3d, taken out of the prototype by
/// design-system/glance/pet-3d/bake.mjs. "PET1", the length of a JSON header, the header, then the numbers.
public struct PetShapes: Sendable {
  public struct Broken: Error {}

  /// Vertices of nine floats: place, normal, how deep inside an ear, the bone that bends it, and how much.
  public struct Mesh: Decodable, Sendable {
    public let vertices, at, indices, indexAt: Int
    public static let stride = 36
  }

  /// A cube of half floats (red, green, blue, 1), six faces a level, each level rougher and half the size; `soft` is the light with no edges,
  /// nine numbers a colour.
  public struct Room: Decodable, Sendable {
    public let side, levels, at: Int
    public let soft: [[Float]]
    public func bytes(_ level: Int) -> Int { (side >> level) * (side >> level) * 8 }
    var isWhole: Bool { [16, 32, 64, 128, 256].contains(side) && levels == 5 && soft.count == 9 && soft.allSatisfy { $0.count == 3 } }
  }

  private struct Header: Decodable {
    let body, bead: Mesh
    let room: Room
    let bytes: Int
  }

  public let body, bead: Mesh
  public let room: Room
  public var data: Data

  /// Everything it points at is inside it: a graphics chip reads what it is told to.
  public init(_ file: Data) throws {
    let (header, data) = try Self.open(file, Header.self), room = header.room
    func isWhole(_ mesh: Mesh) -> Bool { data.fits(mesh.at, mesh.vertices, of: Mesh.stride) && data.points(mesh.indexAt, mesh.indices, below: mesh.vertices) }
    guard data.count == header.bytes, isWhole(header.body), isWhole(header.bead) else { throw Broken() }
    guard room.isWhole, data.fits(room.at, 6 * (0..<room.levels).map(room.bytes).reduce(0, +), of: 1) else { throw Broken() }
    (body, bead, self.room, self.data) = (header.body, header.bead, room, data)
  }

  fileprivate static func open<Header: Decodable>(_ file: Data, _: Header.Type) throws -> (Header, Data) {
    guard file.count > 8, file.prefix(4) == Data("PET1".utf8) else { throw Broken() }
    let length = Int(file.dropFirst(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
    guard file.count - 8 >= length, let header = try? JSONDecoder().decode(Header.self, from: file.dropFirst(8).prefix(length)) else { throw Broken() }
    return (header, Data(file.dropFirst(8 + length)))
  }

  /// A mesh's vertices, for a test.
  func numbers(_ mesh: Mesh) -> [[Float]] {
    data.withUnsafeBytes { raw in
      let all = UnsafeRawBufferPointer(rebasing: raw[mesh.at..<mesh.at + mesh.vertices * Mesh.stride]).bindMemory(to: Float.self)
      return (0..<mesh.vertices).map { Array(all[$0 * 9..<$0 * 9 + 9]) }
    }
  }
}

private extension Data {
  func fits(_ at: Int, _ count: Int, of size: Int) -> Bool { at >= 0 && at % 4 == 0 && count > 0 && count < 1 << 24 && at <= self.count && count * size <= self.count - at }
  /// Triangles, none of them with a corner past the vertices.
  func points(_ at: Int, _ count: Int, below vertices: Int) -> Bool {
    guard fits(at, count, of: 4), count % 3 == 0 else { return false }
    return withUnsafeBytes { raw in UnsafeRawBufferPointer(rebasing: raw[at..<at + count * 4]).bindMemory(to: UInt32.self).allSatisfy { Int($0) < vertices } }
  }
}

/// The dragon's: Web/pet-3d/dragon.pet, out of the same script. One pile of vertices, drawn in four parts, and what its wings are painted with.
public struct PetDragonShapes: Sendable {
  public struct Part: Decodable, Sendable { public let indices, indexAt: Int }
  /// Drawn from the wing's joints: only how its points hang together.
  public struct Sheet: Decodable, Sendable { public let indices, indexAt, vertices: Int }
  public struct Picture: Decodable, Sendable { public let at, bytes: Int }
  public struct Pictures: Decodable, Sendable { public let eyes, wing: Picture }

  private struct Header: Decodable {
    let vertices, at, places, bytes, gem, mouth, glow, horn: Int
    let hide, solid, small, eyes: Part
    let web, rib: Sheet
    let materials: [[Float]]
    let pictures: Pictures
  }

  /// A vertex: its place (3 floats), normal and material (4 shorts), four numbers for its look, four halves more, the three places it goes with
  /// (bytes), and how much with the second and third (2 shorts).
  public static let stride = 52
  public let vertices, at, places: Int
  /// With scales; the rest that throws a shadow; what throws none; and the eyes with their picture.
  public let hide, solid, small, eyes: Part
  public let web, rib: Sheet
  /// Colour, 1 when it is a light; metal, rough, coat, the coat's rough; its own glow.
  public let materials: [[Float]]
  /// The ones that change: the stone, the inside of its mouth, the dots on its cheeks. And what the ribs are made of.
  public let gem, mouth, glow, horn: Int
  public let pictures: Pictures
  public var data: Data

  public init(_ file: Data) throws {
    let (h, data) = try PetShapes.open(file, Header.self), kinds = h.materials.count
    guard data.count == h.bytes, data.fits(h.at, h.vertices, of: Self.stride), h.places == PetDragonRig.count, h.web.vertices == 1425, h.rib.vertices == 170,
          kinds > 0, h.materials.allSatisfy({ $0.count == 12 }), [h.gem, h.mouth, h.glow, h.horn].allSatisfy((0..<kinds).contains),
          [h.hide, h.solid, h.small, h.eyes].allSatisfy({ data.points($0.indexAt, $0.indices, below: h.vertices) }),
          [h.web, h.rib].allSatisfy({ data.points($0.indexAt, $0.indices, below: $0.vertices) }),
          [h.pictures.eyes, h.pictures.wing].allSatisfy({ data.fits($0.at, $0.bytes, of: 1) }),
          data.withUnsafeBytes({ raw in
            (0..<h.vertices).allSatisfy { i in
              let v = h.at + i * Self.stride
              return Int(raw.loadUnaligned(fromByteOffset: v + 18, as: UInt16.self)) < kinds && raw[v + 44] < h.places && raw[v + 45] < h.places && raw[v + 46] < h.places
            }
          })
    else { throw PetShapes.Broken() }
    (vertices, at, places, hide, solid, small, eyes, web, rib) = (h.vertices, h.at, h.places, h.hide, h.solid, h.small, h.eyes, h.web, h.rib)
    (materials, gem, mouth, glow, horn, pictures, self.data) = (h.materials, h.gem, h.mouth, h.glow, h.horn, h.pictures, data)
  }
}
