import AVKit
import GlanceCore
import GlanceKit
import QuickLookThumbnailing
import SwiftUI

// The files a reply names, where they stand in it (spec 2026-12-25-hyperviz-live-page-design.md §2). Replica: hyperlive.css.

/// Files of one kind in a row.
struct ReplyFilesView: View {
    /// Each with its place in the reply.
    let files: [(index: Int, file: ReplyFile)]
    /// The session's folder: a relative path starts there.
    let root: String?
    /// The part Listen reads.
    var lit: Int?
    /// Opens a document; nil where links don't open.
    var open: ((URL) -> Void)?

    var body: some View {
        switch files.first?.file.kind {
        case .video:
            FlowRow(spacing: 16) {
                ForEach(files, id: \.index) { VideoTile(file: $0.file, path: path($0.file), lit: $0.index == lit) }
            }
        case .sound:
            VStack(spacing: 2) { ForEach(files, id: \.index) { SoundRow(file: $0.file, path: path($0.file), lit: $0.index == lit) } }
                .padding(.horizontal, -10)
        case .document:
            VStack(spacing: 2) { ForEach(files, id: \.index) { DocumentRow(file: $0.file, path: path($0.file), lit: $0.index == lit, open: open) } }
                .padding(.horizontal, -10)
        case nil:
            EmptyView()
        }
    }

    private func path(_ file: ReplyFile) -> String { PathLinks.resolve(PathLinks.parse(file.path).path, relativeTo: root) ?? file.path }
}

/// A file's name and its sentence.
private struct FileWords: View {
    let title: String
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.studio(13.5, .medium)).foregroundStyle(StudioColors.ink).lineLimit(1).truncationMode(.tail)
            if !note.isEmpty { replyLine(note).font(.studio(12.5)).lineSpacing(1).foregroundStyle(StudioColors.muted).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Where a file was: quiet, and it says so.
private struct LostFile: View {
    let file: ReplyFile
    let path: String
    let icon: StudioIcons.Name

    var body: some View {
        let there = FileManager.default.fileExists(atPath: path)
        HStack(spacing: 14) {
            StudioIcon(icon, size: 15).frame(width: 32, height: 32)
                .overlay(Circle().strokeBorder(StudioColors.line3, lineWidth: 1))
            VStack(alignment: .leading, spacing: 0) {
                Text(file.title).font(.studio(13.5, .medium)).lineLimit(1)
                Text(there ? "\(file.name) can't be played" : "\(file.name) isn't there any more").font(.studio(12.5)).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(StudioColors.muted)
        .padding(.horizontal, 10).frame(height: 68)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// The ground of a row: lit while Listen reads it, raised under the pointer.
    func rowGround(lit: Bool, raised: Bool) -> some View {
        background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(lit ? StudioColors.coral.opacity(0.12) : raised ? StudioColors.card : .clear))
            .animation(.easeOut(duration: 0.16), value: raised)
            .animation(.easeOut(duration: 0.2), value: lit)
    }
}

// MARK: Sounds

struct SoundRow: View {
    let file: ReplyFile
    let path: String
    var lit = false
    @ObservedObject private var player = SoundPlayer.shared
    @State private var facts: SoundFacts?
    @State private var lost = false
    @State private var hovering = false
    @State private var overPlay = false

    private var isMine: Bool { player.path == path }
    private var playing: Bool { isMine && player.isPlaying }

    var body: some View {
        Group {
            if lost {
                LostFile(file: file, path: path, icon: .file)
            } else {
                ViewThatFits(in: .horizontal) {
                    row(name: 240, gap: 14).frame(minWidth: 0, idealWidth: 640, maxWidth: .infinity)
                    row(name: 132, gap: 12)
                }
                .padding(.horizontal, 10).frame(height: 68)
                .rowGround(lit: lit, raised: hovering || playing)
                .onHover { hovering = $0 }
            }
        }
        .task(id: path) {
            facts = await SoundFacts.read(path)
            lost = facts == nil
        }
    }

    private func row(name: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            Button { player.toggle(path) } label: {
                StudioIcon(playing ? .pause : .play, size: playing ? 15 : 13)
                    .background { if !playing { StudioIconFill(.play, size: 13) } }
                    .foregroundStyle(playing ? StudioColors.onCoral : StudioColors.ink)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(playing ? StudioColors.coral : overPlay ? StudioColors.line3 : StudioColors.chip))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { overPlay = $0 }
            .help(playing ? "Pause" : "Play")
            .accessibilityLabel("\(playing ? "Pause" : "Play") \(file.title)")
            FileWords(title: file.title, note: file.note).frame(width: name)
                .help(path)
            SoundWave(path: path, facts: facts, title: file.title, playing: playing)
            Text(facts.map { playTime($0.seconds) } ?? "").font(.studioMono(11.5)).monospacedDigit().foregroundStyle(StudioColors.muted)
                .lineLimit(1).fixedSize().frame(minWidth: 34, alignment: .trailing)
        }
    }
}

/// The sound's shape, coral as far as it was played. Press or drag to go there, ← and → for five seconds.
private struct SoundWave: View {
    let path: String
    let facts: SoundFacts?
    let title: String
    let playing: Bool
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { space in
            // Only a sound that plays is drawn again.
            SwiftUI.TimelineView(.animation(minimumInterval: 0.1, paused: !playing)) { _ in
                Canvas { context, size in
                    guard let facts else { return }
                    let bars = max(1, Int(size.width / 4)), at = SoundPlayer.shared.time(path) / max(facts.seconds, 0.01)
                    for bar in 0..<bars {
                        let share = Double(bar) / Double(bars), peak = CGFloat(facts.peaks[Int(share * Double(facts.peaks.count))])
                        let tall = max(2, peak * 26)
                        context.fill(Path(roundedRect: CGRect(x: CGFloat(bar) * 4, y: (size.height - tall) / 2, width: 2, height: tall), cornerRadius: 1),
                                     with: .color(share < at ? StudioColors.coral : StudioColors.ink.opacity(0.34)))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard let facts else { return }
                SoundPlayer.shared.seek(path, to: drag.location.x / max(space.size.width, 1) * facts.seconds)
            })
        }
        .frame(height: 28)
        .opacity(facts == nil ? 0 : 1)
        .animation(.easeOut(duration: 0.16), value: facts == nil)
        .focusable(interactions: .activate).focused($focused).focusEffectDisabled()
        .overlay { if focused { RoundedRectangle(cornerRadius: 4).stroke(StudioColors.coral, lineWidth: 2).padding(-3) } }
        .onKeyPress(.leftArrow) { move(-5); return .handled }
        .onKeyPress(.rightArrow) { move(5); return .handled }
        .accessibilityElement()
        .accessibilityLabel("Position in \(title)")
        .accessibilityValue("\(playTime(SoundPlayer.shared.time(path))) of \(playTime(facts?.seconds ?? 0))")
        .accessibilityAdjustableAction { move($0 == .increment ? 5 : -5) }
    }

    private func move(_ seconds: Double) { SoundPlayer.shared.seek(path, to: SoundPlayer.shared.time(path) + seconds) }
}

// MARK: Videos

/// A video in its true shape: its first frame, and the player in the same place once pressed.
struct VideoTile: View {
    let file: ReplyFile
    let path: String
    var lit = false
    @State private var frame: CGImage?
    @State private var seconds: Double?
    @State private var lost = false
    @State private var player: AVPlayer?
    @State private var hovering = false

    var body: some View {
        if lost {
            LostFile(file: file, path: path, icon: .film).frame(width: 340)
        } else {
            let shape = VideoShape.of(path)
            VStack(alignment: .leading, spacing: 10) {
                picture.aspectRatio(shape, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1).allowsHitTesting(false))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(file.title).font(.studio(13.5, .medium)).foregroundStyle(StudioColors.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text(seconds.map { playTime($0) } ?? " ").font(.studioMono(11.5)).monospacedDigit().fixedSize()
                    }
                    if !file.note.isEmpty { replyLine(file.note).font(.studio(12.5)).lineSpacing(1).fixedSize(horizontal: false, vertical: true) }
                }
                .foregroundStyle(StudioColors.muted)
            }
            .frame(minWidth: 0, idealWidth: 292 * shape, maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(lit ? StudioColors.coral.opacity(0.12) : .clear).padding(-8))
            .animation(.easeOut(duration: 0.2), value: lit)
            .help(path)
            .task(id: path) {
                let url = URL(fileURLWithPath: path)
                seconds = await VideoThumbnail.duration(of: url)
                lost = seconds == nil
                frame = await VideoThumbnail.image(of: url, maxSide: 1040)
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let player {
            MoviePlayer(player: player)
        } else {
            Button {
                let next = AVPlayer(url: URL(fileURLWithPath: path))
                player = next
                next.play()
            } label: {
                ZStack {
                    StudioColors.card
                    if let frame { Image(decorative: frame, scale: 2).resizable() }
                    StudioIcon(.play, size: 18).background { StudioIconFill(.play, size: 18) }.offset(x: 1)
                        .foregroundStyle(hovering ? StudioColors.onCoral : .white)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(hovering ? StudioColors.coral : StudioColors.mediaScrim.opacity(0.72)))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.16), value: hovering)
            .accessibilityLabel("Play \(file.title)")
        }
    }
}

/// macOS' own player with its controls. It stops when it leaves the screen.
struct MoviePlayer: View {
    let player: AVPlayer

    var body: some View {
        PlayerView(player: player)
            // Its own controls start it too.
            .onReceive(player.publisher(for: \.timeControlStatus)) { if $0 == .playing { SoundPlayer.shared.started(player) } }
            .onDisappear { player.pause() }
    }

    /// Not SwiftUI's `VideoPlayer`: with it alone the linker drops AVKit, and the first video ends the app
    /// ("failed to demangle superclass of VideoPlayerView").
    private struct PlayerView: NSViewRepresentable {
        let player: AVPlayer

        func makeNSView(context: Context) -> AVPlayerView {
            let view = ClickPlayerView()
            view.player = player
            return view
        }

        func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
    }
}

/// A click on the picture plays and pauses. A narrow video has one button in its middle: macOS' bar needs 213 pt
/// and pushes a narrower view wider, over what stands beside it.
private final class ClickPlayerView: AVPlayerView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        guard let overlay = contentOverlayView else { return }
        // Over the picture and under the controls, which keep their own clicks.
        // A recognizer, as AVKit's own one holds back mouseDown.
        let clicks = NSView(frame: overlay.bounds)
        clicks.autoresizingMask = [.width, .height]
        clicks.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(toggle)))
        overlay.addSubview(clicks)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ size: NSSize) {
        // Below 280 the bar has no room left for its scrubber.
        let style: AVPlayerViewControlsStyle = size.width < 280 ? .minimal : .inline
        if size.width > 0, controlsStyle != style { controlsStyle = style }
        super.setFrameSize(size)
    }

    @objc private func toggle() {
        guard let player else { return }
        if player.timeControlStatus != .paused { return player.pause() }
        if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
        player.play()
    }
}

// MARK: Documents

extension EnvironmentValues {
    /// The page or file in front in the side panel beside this view: its row and its links are lit.
    @Entry var frontPage: URL?
}

/// A file name too long for its place is cut in its middle, as in the Finder: its end says what kind of file it is.
struct FileNameText: View {
    let name: String

    var body: some View {
        HStack(spacing: 0) {
            Text(name.dropLast(9)).lineLimit(1).truncationMode(.tail)
            Text(name.suffix(9)).lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name)
    }
}

/// As wide as its content, up to a limit.
struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, width, proposal.width ?? .infinity), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// A document with a small picture of its first page. The whole row opens it.
struct DocumentRow: View {
    let file: ReplyFile
    let path: String
    var lit = false
    let open: ((URL) -> Void)?
    @Environment(\.frontPage) private var front
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    private var url: URL { URL(fileURLWithPath: path) }
    private var isFront: Bool { front?.isFileURL == true && front?.path == path }

    var body: some View {
        Button { open?(url) } label: {
            // The ideal width is where the file's name has room.
            ViewThatFits(in: .horizontal) {
                row(named: true).frame(minWidth: 0, idealWidth: 460, maxWidth: .infinity)
                row(named: false)
            }
            .padding(.leading, 10).padding(.trailing, 12).frame(height: 68)
            .rowGround(lit: lit, raised: hovering || isFront)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(open == nil)
        .onHover { hovering = $0 }
        .help(path)
        .accessibilityLabel([file.title, file.note, file.name].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isFront ? .isSelected : [])
        .task(id: path) {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 40, height: 52), scale: 2, representationTypes: .thumbnail)
            thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }

    private func row(named: Bool) -> some View {
        HStack(spacing: 14) {
            ZStack(alignment: .leading) {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.white.opacity(0.14), lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 2.5, y: 2)
                } else {
                    StudioIcon(.file, size: 24).foregroundStyle(StudioColors.muted).frame(width: 40)
                }
            }
            .frame(width: 40, height: 52, alignment: .leading)
            FileWords(title: file.title, note: file.note.isEmpty ? ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath : file.note)
            if named, !file.label.isEmpty {
                AtMost(width: 190) { FileNameText(name: file.name) }.font(.studio(12.5)).foregroundStyle(StudioColors.muted).layoutPriority(1)
            }
            StudioIcon(.panel, size: 15).foregroundStyle(isFront ? StudioColors.coralInk : hovering ? StudioColors.ink : StudioColors.muted)
        }
    }
}
