import AppKit
import GlanceCore
import GlanceKit
import SwiftUI

/// The one small bubble beside the pet while they talk (spec 2026-12-23-pet-play-design.md): the user's words as they're made
/// out, then what the pet says, and its detail behind Show more. It never takes the keyboard.
@MainActor
final class PetCaption {
    private let talk: PetTalk
    private var window: GlanceKeyPanel?
    private var caption: PetTalk.Caption?
    private var isOpen = false

    init(_ talk: PetTalk) { self.talk = talk }

    func show(_ caption: PetTalk.Caption?) {
        self.caption = caption
        isOpen = false
        // Another panel has its place: the voice is enough.
        guard let caption, !NeedsYouPanel.shared.isOpen, !PetOrb.shared.box.isOpen else { return hide() }
        draw()
        window?.orderFrontRegardless()
        guard !caption.isUser else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: caption.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    func hide() {
        caption = nil
        window?.orderOut(nil)
    }

    func place() {
        guard caption != nil, let window, let frame = PetOrb.shared.beside(window.frame.size) else { return }
        window.setFrame(frame, display: true)
    }

    private func draw() {
        guard let caption else { return }
        let window = self.window ?? {
            let window = GlanceKeyPanel(title: "")
            window.becomesKeyOnlyIfNeeded = true
            return window
        }()
        self.window = window
        let view = PetCaptionView(caption: caption, detail: isOpen ? detail(caption.more) : nil, more: { [weak self] in
            self?.isOpen = true
            self?.talk.isReading = true
            self?.draw()
        }, hover: { [weak self] in
            // Show more swaps the view under the pointer, which counts as leaving the old one.
            self?.talk.isReading = $0 || self?.window?.frame.contains(NSEvent.mouseLocation) == true
        })
        window.contentView = FirstMouseHostingView(rootView: view)
        guard let frame = PetOrb.shared.beside(Self.size(of: view)) else { return }
        window.setFrame(frame, display: true)
    }

    /// As wide as its words want, and as tall as they are at that width: `fittingSize` alone counts one line.
    static func size(of view: some View) -> CGSize {
        let width = NSHostingView(rootView: view).fittingSize.width
        return CGSize(width: width, height: NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 2000)).height)
    }

    /// Its height is known before it shows: it scrolls when long.
    private func detail(_ markdown: String?) -> (markdown: String, height: CGFloat)? {
        guard let markdown else { return nil }
        let view = GlanceMarkdown(markdown: markdown, size: 12.5, lineSpacing: 4, open: nil).frame(width: PetCaptionView.width)
        return (markdown, min(Self.size(of: view).height, 260))
    }
}

private struct PetCaptionView: View {
    static let width: CGFloat = 280

    let caption: PetTalk.Caption
    let detail: (markdown: String, height: CGFloat)?
    let more: () -> Void
    let hover: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption.text)
                .font(.studio(13.5, .medium)).foregroundStyle(caption.isUser ? StudioColors.muted : StudioColors.ink)
                .lineSpacing(3).lineLimit(8)
            if let detail {
                Rectangle().fill(StudioColors.line2).frame(height: 1)
                ScrollView {
                    GlanceMarkdown(markdown: detail.markdown, size: 12.5, lineSpacing: 4) { SessionTimelineView.openLink($0, window: nil, directory: nil) }
                        .frame(width: Self.width, alignment: .leading)
                }
                .frame(width: Self.width, height: detail.height)
            } else if caption.more != nil {
                Button("Show more", action: more)
                    .buttonStyle(.plain)
                    .font(.studio(12, .medium)).foregroundStyle(StudioColors.muted)
            }
        }
        .frame(maxWidth: detail == nil ? 242 : Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StudioColors.solid))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(StudioColors.line3, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
        .onHover(perform: hover)
        .padding(8)
    }
}
