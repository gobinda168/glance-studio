import Foundation
import Testing
@testable import GlanceCore
@testable import GlanceKit

@Test func theMemorysSwitchIsInItsFileAndOffNeverMakesOne() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("memory-switch-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  let file = folder.appendingPathComponent("memory.sqlite")
  #expect(!MemoryService.write(on: false, file: file))
  #expect(!FileManager.default.fileExists(atPath: folder.path))
  #expect(MemoryService.write(on: true, file: file))
  #expect(MemoryTools.isOn(file: file))
  #expect(!MemoryService.write(on: false, file: file))
  #expect(!MemoryTools.isOn(file: file))
  // A damaged one is moved aside and starts again, on.
  try Data(repeating: 0x41, count: 4096).write(to: file)
  #expect(MemoryService.write(on: true, file: file))
  #expect(MemoryTools.isOn(file: file))
  #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("memory-damaged-") })
}
