import AppKit
import GlanceCore
import SwiftUI

/// Text whose links light up under the pointer and have a right-click menu, and whose code stands on rounded chips. SwiftUI's `Text` opens a link but gives it
/// neither, so each one gets a clear area over its words; the rest of the text stays selectable.
struct LinkedText: View {
    let string: AttributedString
    /// nil where links don't open: they are only coloured.
    let open: ((URL) -> Void)?
    /// The piece under the pointer: a link that wraps has one on each line.
    @State private var hovered: Int?
    @Environment(\.frontPage) private var front

    private struct Link: TextAttribute {
        let index: Int
        let url: URL
    }

    private struct Code: TextAttribute {}

    private struct Piece {
        let link: Link
        let isCode: Bool
        let frame: CGRect
        let ascent: CGFloat
    }

    private struct Chip {
        var frame: CGRect
        let link: Link?
    }

    /// The room `GlanceMarkdown` leaves beside code for its chip.
    static let chipPadding: CGFloat = 5

    var body: some View {
        // Without a background of its own, code gets a chip.
        if string.runs.contains(where: { Self.isChip($0) }) {
            links.backgroundPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    let chips = Self.chips(layouts, in: proxy), lit = lit(Self.pieces(layouts, in: proxy))
                    ForEach(chips.indices, id: \.self) { index in
                        let chip = chips[index], isLit = chip.link.map { $0.index == lit || isFront($0.url) } ?? false
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(isLit ? StudioColors.coral.opacity(0.16) : StudioColors.chip)
                            .frame(width: chip.frame.width, height: chip.frame.height)
                            .offset(x: chip.frame.minX, y: chip.frame.minY)
                            .animation(.easeOut(duration: 0.16), value: isLit)
                    }
                }
                .accessibilityHidden(true)
            }
        } else {
            links
        }
    }

    /// The link under the pointer.
    private func lit(_ pieces: [Piece]) -> Int? { hovered.flatMap { pieces.indices.contains($0) ? pieces[$0].link.index : nil } }

    private func isFront(_ url: URL) -> Bool {
        guard let front else { return false }
        return front == url || (front.isFileURL && url.isFileURL && front.path == url.path)
    }

    private static func isChip(_ run: AttributedString.Runs.Run) -> Bool {
        run.inlinePresentationIntent?.contains(.code) == true && run.backgroundColor == nil
    }

    @ViewBuilder private var links: some View {
        if let open, string.runs.contains(where: { $0.link != nil }) {
            text.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in
                    let pieces = Self.pieces(layouts, in: proxy)
                    let lit = lit(pieces)
                    ForEach(pieces.indices, id: \.self) { index in
                        area(pieces[index], index: index, lit: pieces[index].link.index == lit, open: open)
                    }
                }
                .accessibilityHidden(true)
            }
        } else if string.runs.contains(where: { Self.isChip($0) }) {
            text
        } else {
            Text(string)
        }
    }

    /// The same text, with its links and its code marked so that the layout can say where they are.
    private var text: Text {
        string.runs[\.link, \.inlinePresentationIntent].enumerated().reduce(Text(verbatim: "")) { text, run in
            let (url, intent, range) = run.element
            var piece = Text(AttributedString(string[range]))
            if intent?.contains(.code) == true, string[range].backgroundColor == nil { piece = piece.customAttribute(Code()) }
            if let url { piece = piece.customAttribute(Link(index: run.offset, url: url)) }
            return text + piece
        }
    }

    /// One chip for each line of a piece of code. The room after its last letter is part of the letter.
    private static func chips(_ layouts: Text.LayoutKey.Value, in proxy: GeometryProxy) -> [Chip] {
        layouts.flatMap { anchored in
            let origin = proxy[anchored.origin]
            return anchored.layout.flatMap { line in
                line.reduce(into: [Chip]()) { chips, run in
                    guard run[Code.self] != nil else { return }
                    let box = run.typographicBounds
                    let frame = CGRect(x: box.rect.minX, y: box.origin.y - box.ascent, width: box.rect.width, height: box.ascent + box.descent)
                        .offsetBy(dx: origin.x, dy: origin.y)
                    // The kerned last letter is a run of its own.
                    if let last = chips.last, abs(last.frame.maxX - frame.minX) < 0.5 { chips[chips.count - 1].frame = last.frame.union(frame) } else { chips.append(Chip(frame: frame, link: run[Link.self])) }
                }
                .map { Chip(frame: CGRect(x: $0.frame.minX - chipPadding, y: $0.frame.minY - 1, width: $0.frame.width + chipPadding, height: $0.frame.height + 2), link: $0.link) }
            }
        }
    }

    private static func pieces(_ layouts: Text.LayoutKey.Value, in proxy: GeometryProxy) -> [Piece] {
        layouts.flatMap { anchored in
            let origin = proxy[anchored.origin]
            return anchored.layout.flatMap { Array($0) }.compactMap { run -> Piece? in
                guard let link = run[Link.self] else { return nil }
                let bounds = run.typographicBounds
                return Piece(link: link, isCode: run[Code.self] != nil, frame: bounds.rect.offsetBy(dx: origin.x, dy: origin.y), ascent: bounds.ascent)
            }
        }
    }

    private func area(_ piece: Piece, index: Int, lit: Bool, open: @escaping (URL) -> Void) -> some View {
        // A button: in a scroll view the text underneath wins over a tap gesture.
        Button { open(piece.link.url) } label: {
            // Code lights its chip.
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(lit && !piece.isCode ? StudioColors.selection : .clear)
                .overlay(alignment: .top) {
                    if lit || isFront(piece.link.url), !piece.isCode { Rectangle().fill(StudioColors.coralInk).frame(height: 1).offset(y: piece.ascent + 2) }
                }
                .contentShape(Rectangle())
                .frame(width: piece.frame.width, height: piece.frame.height)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { inside in
            if inside { hovered = index } else if hovered == index { hovered = nil }
        }
        .pointerStyle(.link)
        .help(piece.link.url.isFileURL ? piece.link.url.path : "")
        .contextMenu { LinkMenu(url: piece.link.url, open: open) }
        .offset(x: piece.frame.minX, y: piece.frame.minY)
    }
}

/// What a right-click on a link offers, as in the terminal (`SurfaceView.menu`).
private struct LinkMenu: View {
    let url: URL
    let open: (URL) -> Void

    var body: some View {
        let scheme = url.scheme?.lowercased() ?? ""
        let isWeb = ["http", "https"].contains(scheme)
        if isWeb {
            if StudioFeatures.shared.isOn(.browser) {
                Button("Open in Glance Browser", systemImage: "globe") {
                    if !DevServerTabs.open(url.absoluteString, from: NSApp.keyWindow) {
                        BrowserTabController.open(url: url, from: NSApp.keyWindow)
                    }
                }
            }
            if BrowserColumn.isEnabled, let terminal = BrowserColumn.controller(NSApp.keyWindow)?.focusedSurface {
                Button("Open in Browser Column", systemImage: "globe") { BrowserColumn.open(url, from: terminal) }
            }
            Button("Open in Default Browser", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(url) }
        } else {
            Button("Open", systemImage: "arrow.up.forward") { open(url) }
        }
        // `#12` has no address of its own.
        if scheme != PullRequestLinks.scheme {
            let isLink = isWeb || scheme == "mailto"
            Divider()
            Button(isLink ? "Copy Link" : "Copy Path", systemImage: "link") {
                let text = url.isFileURL ? url.path(percentEncoded: false) : url.absoluteString
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(isLink ? text : text.removingPercentEncoding ?? text, forType: .string)
            }
        }
    }
}
