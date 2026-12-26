import AppKit
import AVFoundation
import GlanceCore
import PDFKit
import Quartz
import SwiftUI

// A file from this Mac in the side panel (spec 2026-12-25-hyperviz-live-page-design.md §4): a tab like any other, its path as
// the address. Replica: hyperfiles.{js,css}.

/// The file a tab shows, followed on disk while it is on screen.
@MainActor
final class ColumnFile: ObservableObject, Identifiable {
    let url: URL
    let kind: PanelFile
    /// Counts up each time the file is to be read again.
    @Published private(set) var version = 0
    @Published private(set) var isGone: Bool

    private struct Stamp: Equatable, Sendable {
        let date: Date?
        let size: Int?
    }

    private var seen: Stamp?

    init(_ url: URL, kind: PanelFile) {
        self.url = url
        let stamp = Self.stamp(url)
        // Drawn as a reply, a very long text is slow to lay out.
        self.kind = kind == .markdown && (stamp?.size ?? 0) > 400_000 ? .quickLook : kind
        seen = stamp
        isGone = stamp == nil
    }

    var path: String { url.path }
    var name: String { url.lastPathComponent }
    var folder: String { PanelFile.folderLabel(path, root: ProjectRoot.find(from: url.deletingLastPathComponent().path)) }

    func reload() {
        isGone = Self.stamp(url) == nil
        version += 1
    }

    /// Looks at the file twice a second; a change counts once it stays the same for one more look.
    func follow() async {
        while !Task.isCancelled {
            let now = await look()
            if now != seen {
                try? await Task.sleep(for: .milliseconds(200))
                if await look() == now {
                    seen = now
                    isGone = now == nil
                    if now != nil { version += 1 }
                }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func look() async -> Stamp? {
        let url = url
        return await Task.detached(priority: .utility) { Self.stamp(url) }.value
    }

    private nonisolated static func stamp(_ url: URL) -> Stamp? {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path) else { return nil }
        return Stamp(date: facts[.modificationDate] as? Date, size: facts[.size] as? Int)
    }
}

struct ColumnFileView: View {
    let model: BrowserColumnModel
    let tab: ColumnTab
    @ObservedObject var file: ColumnFile

    var body: some View {
        Group {
            if file.isGone {
                ColumnGone(file: file)
            } else {
                switch file.kind {
                case .pdf: PDFPages(url: file.url, version: file.version) { open($0) }
                case .web: if let page = tab.page { ColumnPage(page: page) }
                case .markdown: ColumnMarkdown(file: file, open: open)
                case .video: ColumnMovie(url: file.url, version: file.version)
                case .quickLook: QuickLookPage(url: file.url, version: file.version)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioColors.background)
        .onChange(of: file.version) { tab.page?.webView.reload() }
        .task(id: ObjectIdentifier(file)) { await file.follow() }
    }

    /// A link inside a document: as one in the reply, its paths starting at the document.
    private func open(_ url: URL) {
        SessionTimelineView.openLink(url, window: model.window, directory: file.url.deletingLastPathComponent().path, terminal: model.surface?.id)
    }
}

/// The file's path in the bar. Too long, the folder gives way first, from its far end.
struct FileAddress: View {
    let folder: String
    let path: String

    var body: some View {
        HStack(spacing: 6) {
            StudioIcon(.folder, size: 12).foregroundStyle(StudioColors.muted)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { start; name }
                HStack(spacing: 0) { start.truncationMode(.head).frame(minWidth: 32, idealWidth: 32, alignment: .leading); name.fixedSize() }
                name
            }
            Spacer(minLength: 0)
        }
        .font(.studio(12.5))
        .padding(.horizontal, 11).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioColors.chip))
        .help(path)
        .accessibilityElement(children: .ignore).accessibilityLabel("Address").accessibilityValue(path)
    }

    private var start: some View { Text(folder == "/" ? folder : folder + "/").foregroundStyle(StudioColors.muted).lineLimit(1) }
    private var name: some View { FileNameText(name: (path as NSString).lastPathComponent).foregroundStyle(StudioColors.ink) }
}

/// What the ⋯ menu offers for a file.
struct FileMenuItems: View {
    let url: URL

    var body: some View {
        if let app = NSWorkspace.shared.urlForApplication(toOpen: url) {
            Button("Open in \(FileManager.default.displayName(atPath: app.path).replacing(/\.app$/, with: ""))") { NSWorkspace.shared.open(url) }
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
    }
}

private struct ColumnGone: View {
    let file: ColumnFile

    var body: some View {
        VStack(spacing: 8) {
            Text("\(file.name) isn't there any more").font(.studio(14, .semibold)).foregroundStyle(StudioColors.ink).padding(.vertical, 1.7)
            Balanced {
                Text("It was in \(file.folder). It may have been moved or deleted.").font(.studio(13)).lineSpacing(3.2)
                    .foregroundStyle(StudioColors.body)
            }
            .padding(.vertical, 1.6).frame(maxWidth: 335)
            StudioButton(title: "Show Folder", style: .soft, height: 28) {
                var folder = file.url.deletingLastPathComponent()
                while folder.path != "/", !FileManager.default.fileExists(atPath: folder.path) { folder.deleteLastPathComponent() }
                NSWorkspace.shared.open(folder)
            }
            .padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 96).padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Markdown in the reply's own type.
private struct ColumnMarkdown: View {
    @ObservedObject var file: ColumnFile
    let open: (URL) -> Void
    @State private var text = ""

    var body: some View {
        ScrollView {
            GlanceMarkdown(markdown: text, size: 14.5, lineSpacing: 5, reading: true, isDocument: true,
                           root: file.url.deletingLastPathComponent().path, open: open)
                .padding(EdgeInsets(top: 24, leading: 24, bottom: 64, trailing: 24))
                .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .task(id: file.version) {
            let url = file.url
            if let read = await Task.detached(operation: { try? Data(contentsOf: url) }).value { text = String(decoding: read, as: UTF8.self) }
        }
    }
}

private struct ColumnMovie: View {
    let url: URL
    let version: Int
    @State private var player = AVPlayer()

    var body: some View {
        MoviePlayer(player: player)
            .task(id: version) { player.replaceCurrentItem(with: AVPlayerItem(url: url)) }
    }
}

/// macOS' own PDF view: select, copy, zoom and links as in Preview.
private struct PDFPages: NSViewRepresentable {
    let url: URL
    let version: Int
    let open: (URL) -> Void

    final class Coordinator: NSObject, PDFViewDelegate {
        var version: Int?
        var open: (URL) -> Void
        init(open: @escaping (URL) -> Void) { self.open = open }
        func pdfViewWillClick(onLink sender: PDFView, with url: URL) { open(url) }
    }

    func makeCoordinator() -> Coordinator { Coordinator(open: open) }

    /// It opens at the first page's edge, which hides the space above it; its real size comes only after the document.
    final class Pages: PDFView {
        private var isPlaced = false

        override func layout() {
            super.layout()
            guard !isPlaced, bounds.width > 1, let pages = documentView else { return }
            isPlaced = true
            DispatchQueue.main.async { pages.scroll(NSPoint(x: 0, y: pages.isFlipped ? 0 : pages.bounds.maxY)) }
        }
    }

    func makeNSView(context: Context) -> PDFView {
        let view = Pages()
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.pageShadowsEnabled = false
        // 12 on screen at the panel's usual width, where an A4 page is drawn at three quarters.
        view.pageBreakMargins = NSEdgeInsets(top: 16, left: 16, bottom: 0, right: 16)
        view.backgroundColor = NSColor(StudioColors.background)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        context.coordinator.open = open
        guard context.coordinator.version != version else { return }
        context.coordinator.version = version
        // Half written, it has no pages yet: what is shown stays.
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return }
        let place = view.currentDestination, number = place?.page.flatMap { view.document?.index(for: $0) }
        view.document = document
        if let place, let number, let page = document.page(at: min(number, document.pageCount - 1)) {
            view.go(to: PDFDestination(page: page, at: place.point))
        }
    }
}

/// macOS' own preview, for the documents that only their apps know.
private struct QuickLookPage: NSViewRepresentable {
    let url: URL
    let version: Int

    func makeCoordinator() -> Box { Box() }
    final class Box { var version: Int? }

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        // SwiftUI ends it (`dismantleNSView`); after its own end it can't be used again.
        view.shouldCloseWithWindow = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        guard context.coordinator.version != version else { return }
        if context.coordinator.version == nil { view.previewItem = url as NSURL } else { view.refreshPreviewItem() }
        context.coordinator.version = version
    }

    static func dismantleNSView(_ view: QLPreviewView, coordinator: Box) { view.close() }
}
