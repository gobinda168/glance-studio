import Combine
import GlanceCore
import SwiftUI

// What a reply's links lead to, and the page that stays still when they open beside it (spec
// 2026-12-25-hyperviz-live-page-design.md §4).

/// The files a reply names that are on this Mac.
@MainActor
enum ReplyLinks {
    private static var known: [String: (at: Date, links: [String: URL])] = [:]

    /// Asked for on every redraw, so an answer is kept for a few seconds.
    static func find(in markdown: String, root: String?) -> [String: URL] {
        let key = (root ?? "") + "\n" + markdown
        if let known = known[key], known.at.timeIntervalSinceNow > -5 { return known.links }
        let roots = root.map { root in [root, ProjectRoot.find(from: root)].reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } } ?? []
        let links = ReplyPaths.find(in: markdown, roots: roots, look: look)
        if known.count > 64 { known.removeAll() }
        known[key] = (Date(), links)
        return links
    }

    /// Before the first draw, so that no word changes after it.
    // shortcut: names on another disk stay plain, because asking a lost network disk stops the app; ask off the main thread if that is missed.
    private static func look(_ path: String) -> ReplyPaths.Found? {
        guard !path.hasPrefix("/Volumes/"), !path.hasPrefix("/Network/") else { return nil }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return nil }
        return isFolder.boolValue ? .folder : .file
    }

    /// Makes links of the files and addresses in `string`. A whole path written as code shows as the file's name.
    static func mark(_ string: inout AttributedString, with links: [String: URL]) {
        let runs = string.runs[\.link, \.inlinePresentationIntent].map { ($0, $1, $2) }
        for (link, intent, range) in runs.reversed() where link == nil {
            let text = String(string[range].characters)
            if intent?.contains(.code) == true {
                if let url = links[text] {
                    string[range].link = url
                    if text.hasPrefix("/") || text.hasPrefix("~/"), !url.hasDirectoryPath, let attributes = string[range].runs.first?.attributes {
                        string.replaceSubrange(range, with: AttributedString((text as NSString).lastPathComponent, attributes: attributes))
                    }
                } else if text.wholeMatch(of: /https?:\/\/\S+/) != nil, let url = URL(string: text), url.host != nil {
                    string[range].link = url
                }
            } else if !links.isEmpty {
                for mention in ReplyPaths.mentions(text) {
                    guard let url = links[String(text[mention])] else { continue }
                    let start = string.index(range.lowerBound, offsetByCharacters: text.distance(from: text.startIndex, to: mention.lowerBound))
                    string[start..<string.index(start, offsetByCharacters: text.distance(from: mention.lowerBound, to: mention.upperBound))].link = url
                }
            }
        }
    }
}

/// Where the parts of the replies stand on the page, so that what was clicked stays there when the side panel takes or gives
/// back room and every line wraps anew.
@MainActor
final class ReadingPlace {
    struct Mark: Hashable {
        let reply: UUID
        let part: Int
    }

    var frames: [Mark: CGRect] = [:]
    private var clicked: (mark: Mark, url: URL)?
    private var held: (mark: Mark, y: CGFloat, until: Date)?

    func click(_ mark: Mark, _ url: URL) {
        clicked = (mark, url)
        hold(mark)
    }

    /// The panel is about to change; `front` is what it still shows.
    func panelChanges(front: URL?) {
        if isHolding || clicked == nil || clicked?.url != front { return }
        hold(clicked!.mark)
    }

    var isHolding: Bool { held.map { $0.until > Date() } ?? false }

    private func hold(_ mark: Mark) {
        held = frames[mark].map { (mark, $0.minY, Date(timeIntervalSinceNow: 1)) }
    }

    /// The page has another width: back to where it was.
    func restore(_ proxy: ScrollViewProxy, height: CGFloat) {
        guard isHolding, let held, let frame = frames[held.mark], abs(height - frame.height) > 1 else { return }
        // The anchor is the same share of the part and of the page.
        proxy.scrollTo(held.mark, anchor: UnitPoint(x: 0, y: held.y / (height - frame.height)))
    }
}

extension EnvironmentValues {
    @Entry var readingPlace: ReadingPlace?
}

extension View {
    /// Keeps `place` when the side panel opens or closes, and tells the replies what is in front there.
    func besidePanel(_ column: BrowserColumnModel?, place: ReadingPlace, proxy: ScrollViewProxy) -> some View {
        modifier(BesidePanel(column: column, place: place, proxy: proxy))
    }
}

private struct BesidePanel: ViewModifier {
    let column: BrowserColumnModel?
    let place: ReadingPlace
    let proxy: ScrollViewProxy
    @State private var front: URL?

    func body(content: Content) -> some View {
        content
            .environment(\.readingPlace, place)
            .environment(\.frontPage, front)
            .onScrollGeometryChange(for: CGSize.self) { $0.containerSize } action: { old, new in
                guard old.width != new.width, place.isHolding else { return }
                place.restore(proxy, height: new.height)
                // The first try measured the old lines.
                DispatchQueue.main.async { place.restore(proxy, height: new.height) }
            }
            .onAppear { front = column?.front }
            .onReceive(column.map { $0.objectWillChange.eraseToAnyPublisher() } ?? Empty().eraseToAnyPublisher()) {
                place.panelChanges(front: column?.front)
                DispatchQueue.main.async { if front != column?.front { front = column?.front } }
            }
    }
}
