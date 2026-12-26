import Foundation
import Testing
@testable import GlanceCore

@Suite struct ReplyPathsTests {
  private let files: Set = ["/p/src/refresh.ts", "/p/README.md", "/u/Desktop/calm.pdf", "/u/Desktop/calm.html"]
  private let folders: Set = ["/p/src", "/p/docs", "/u/Desktop"]
  private func find(_ text: String) -> [String: URL] {
    ReplyPaths.find(in: text, roots: ["/p"]) { files.contains($0) ? .file : folders.contains($0) ? .folder : nil }
  }

  @Test func filesThatAreThereAreFound() {
    let links = find("The fix is in `src/refresh.ts:12`, see /u/Desktop/calm.pdf. Nothing in `src/gone.ts`.")
    #expect(links == ["src/refresh.ts:12": URL(string: "file:///p/src/refresh.ts#L12")!, "/u/Desktop/calm.pdf": URL(fileURLWithPath: "/u/Desktop/calm.pdf")])
    #expect(PathLinks.parse(links["src/refresh.ts:12"]!.absoluteString) == PathLink(path: "/p/src/refresh.ts", line: 12, column: nil))
  }

  @Test func aNameAloneIsLookedForWhereTheReplyPoints() {
    #expect(find("Both are in `/u/Desktop`: calm.pdf and `calm.html`.").keys.sorted() == ["/u/Desktop", "calm.html", "calm.pdf"])
    #expect(find("Look at `calm.html`.").isEmpty)
  }

  @Test func codeAndLinksAreLeftAlone() {
    #expect(find("```\nsrc/refresh.ts\n```\n[README.md](https://a.b/README.md) `docs` `npm test` `/clear` https://a.b/README.md").isEmpty)
  }
}

@Suite struct PanelFileTests {
  @Test func kinds() {
    #expect(["/a.PDF", "/a.html", "/a.md", "/a.csv", "/a.MP4", "/a.mov", "/a.ts", "/a.png", "/a.mp3", "/a"].map(PanelFile.init(path:))
      == [.pdf, .web, .markdown, .quickLook, .video, .video, nil, nil, nil, nil])
    #expect(PanelFile.isEditable("/a.csv") && !PanelFile.isEditable("/a.pdf"))
  }

  @Test func theFolderIsNamedShort() {
    #expect(PanelFile.folderLabel("/u/p/docs/a.md", root: "/u/p", home: "/u") == "docs")
    #expect(PanelFile.folderLabel("/u/p/a.md", root: "/u/p", home: "/u") == "~/p")
    #expect(PanelFile.folderLabel("/u/a.md", root: "/u", home: "/u") == "~")
    #expect(PanelFile.folderLabel("/tmp/x/a.md", root: "/tmp/x", home: "/u") == "/tmp/x")
  }

  @Test func filesComeBackAfterARelaunch() {
    let file = URL(fileURLWithPath: "/u/my page.html"), saved = BrowserColumnSaved.make(open: true, width: nil, urls: [file, URL(fileURLWithPath: "/u/a.ts")], selected: 0)
    #expect(saved?.restoredURLs == [file, nil])
  }
}
