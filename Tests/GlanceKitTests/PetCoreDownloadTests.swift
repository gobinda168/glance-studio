import Foundation
import Testing
@testable import GlanceKit

struct PetCoreDownloadTests {
  @Test func aWrongDownloadIsNotKept() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = folder.appendingPathComponent("download"), place = folder.appendingPathComponent("core/model.gguf")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("hello".utf8).write(to: file)
    #expect(PetCore.keep(file, status: 404, error: nil, at: place) != nil)
    #expect(PetCore.keep(file, status: 200, error: nil, at: place) != nil && !FileManager.default.fileExists(atPath: place.path))
    let hello = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
    #expect(PetCore.keep(file, status: 200, error: nil, sha256: hello, at: place) == nil && FileManager.default.fileExists(atPath: place.path))
  }
}
