import Foundation
import Testing
@testable import GlanceCore

/// A temp folder as the disk spells it.
private func withFolder(_ body: (String) throws -> Void) throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("project-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  let real = try #require(realpath(folder.path, nil))
  defer { free(real) }
  try body(String(cString: real))
}

private func make(_ path: String, _ text: String? = nil) throws {
  let url = URL(fileURLWithPath: path)
  try FileManager.default.createDirectory(at: text == nil ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true)
  if let text { try Data(text.utf8).write(to: url) }
}

@Test func aProjectIsTheMainRepository() throws {
  try withFolder { home in
    try make(home + "/Code/App/.git/worktrees/fix/commondir", "../..\n")
    try make(home + "/Code/App/Sources/Deep")
    try make(home + "/Code/fix-worktree/.git", "gitdir: \(home)/Code/App/.git/worktrees/fix\n")
    try make(home + "/Code/loose")
    let project = home + "/Code/App"
    #expect(MemoryProject.of(project, home: home) == project)
    #expect(MemoryProject.of(project + "/Sources/Deep", home: home) == project)
    #expect(MemoryProject.of(home + "/Code/fix-worktree", home: home) == project)
    #expect(MemoryProject.of(home + "/Code/loose", home: home) == home + "/Code/loose")
    // A worktree that's gone can't be matched any more.
    #expect(MemoryProject.of(home + "/Code/gone", home: home)?.hasSuffix("/Code/gone") == true)
    if FileManager.default.fileExists(atPath: home + "/code/app") { // a Mac's usual disk, blind to case
      #expect(MemoryProject.of(home + "/code/app", home: home) == project)
    }
  }
}

@Test func homeAndGlancesOwnFolderAreNoProject() throws {
  try withFolder { home in
    try make(home + "/Library/Application Support/Glance/Assistant")
    #expect(MemoryProject.of("/", home: home) == nil)
    #expect(MemoryProject.of(home, home: home) == nil)
    #expect(MemoryProject.of(home + "/Library/Application Support/Glance/Assistant", home: home) == nil)
  }
}

@Test func aNotesFolderNameLeadsBackToItsProject() throws {
  try withFolder { base in
    try make(base + "/Code/my.app-two/docs")
    try make(base + "/Code/my")
    let name = { ClaudeProjectFolder.name(for: base + $0) }
    #expect(MemoryProject.folder(named: name("/Code/my.app-two"), in: base) == base + "/Code/my.app-two")
    #expect(MemoryProject.folder(named: name("/Code/my.app-two/docs"), in: base) == base + "/Code/my.app-two/docs")
    #expect(MemoryProject.folder(named: name("/Code/deleted"), in: base) == nil)
    // From the top, as the scan does it.
    #expect(MemoryProject.folder(named: name("/Code/my")) == base + "/Code/my")
  }
}
