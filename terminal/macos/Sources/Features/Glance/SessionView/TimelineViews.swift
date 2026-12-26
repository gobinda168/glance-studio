import AVKit
import AppKit
import GlanceCore
import GlanceKit
import SwiftUI

/// The session timeline in the Glance view (spec 2026-11-01-command-center-design.md §2): the prompts, Claude's prose,
/// quiet tool rows on a thin rail, edit diffs, Bash results, inline media, subagents nested under their Task, and the
/// live line. Not named TimelineView: that would shadow SwiftUI.TimelineView module-wide.
struct SessionTimelineView: View {
    @ObservedObject var model: SessionViewModel
    /// Of each turn the question, the answer and one line; otherwise every step.
    let calm: Bool
    /// The rows show proof marks (check results, unbacked claims), so they redraw when the proof changes.
    @ObservedObject private var proof: ProofModel
    @ObservedObject private var explainers: ExplainerModel

    init(model: SessionViewModel, calm: Bool) {
        self.model = model
        self.calm = calm
        _proof = ObservedObject(wrappedValue: model.proof)
        _explainers = ObservedObject(wrappedValue: model.explainers)
    }

    /// The bottom of the content is within reach, so new rows keep it in view; otherwise "Jump to latest" shows.
    @State private var atBottom = true
    @State private var place = ReadingPlace()
    @State private var viewport: CGFloat = 0

    private static let bottomID = "live", newestID = "newest"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.timeline.truncated {
                        Text("Earlier messages aren't shown (large transcript)")
                            .font(.studio(11.5)).foregroundStyle(StudioColors.muted)
                            .padding(.top, calm ? 24 : 0).padding(.bottom, 12)
                    }
                    let media = mediaByBlock
                    if calm {
                        let page = model.calm
                        if page.newest > 0, !model.timeline.truncated { Color.clear.frame(height: 24) }
                        calmItems(page.items[..<page.newest], media.after, ctx: context)
                        // As tall as the view, so the newest question can stand at its top with the earlier ones above.
                        // shortcut: an opened turn's steps are all drawn at once; a lazy stack here if long ones stutter.
                        VStack(alignment: .leading, spacing: 0) {
                            calmItems(page.items[page.newest...], media.after, ctx: context)
                            if StudioFeatures.shared.tasksOn, let session = model.link?.sessionID {
                                SuggestedUnderReply(session: session, since: page.since, window: model.controller?.window).id(session)
                            }
                            ending
                        }
                        .padding(.top, 24)
                        .frame(maxWidth: .infinity, minHeight: max(0, viewport - 24), alignment: .topLeading)
                        .id(Self.newestID)
                    } else {
                        ForEach(media.first, id: \.capture.id) { TimelineMediaRow(capture: $0.capture, url: proof.mediaURL($0.capture)) }
                        let fold = explainers.fold(blocks: model.blocks)
                        ForEach(model.blocks) { block in
                            if let line = fold.lines[block.id] { ExplainerStepsLine(line: line, explainers: explainers) }
                            if !fold.hidden.contains(block.id) {
                                TimelineBlockView(block: block, ctx: context).id(block.id)
                            }
                            mediaRows(media.after[block.id])
                        }
                        ending
                    }
                }
                .padding(.top, calm ? 0 : 24).padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // The calm page is read from its question down; the full timeline is followed at its end.
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(calm ? .top : .bottom, for: .sizeChanges)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
            .onAppear { if calm { proxy.scrollTo(Self.newestID, anchor: .top) } }
            // `.hidden` still shows the bar with a mouse connected.
            .scrollIndicators(.never)
            .onScrollGeometryChange(for: ScrollMetrics.self) { geometry in
                ScrollMetrics(content: geometry.contentSize.height, visibleMaxY: geometry.visibleRect.maxY,
                              container: geometry.containerSize.height)
            } action: { old, new in
                // The content grew or the viewport resized while the bottom was in view: stay on the bottom (the
                // distance only looks big because of the growth). Otherwise it is the user scrolling.
                if Date() < explainers.followPausedUntil {
                    // A new explainer is on screen: its top stays in view while it takes its height.
                    atBottom = false
                } else if calm || place.isHolding {
                    if new.isNearBottom != atBottom { atBottom = new.isNearBottom }
                } else if old.isNearBottom, old.content != new.content || old.container != new.container {
                    proxy.scrollTo(Self.bottomID, anchor: .bottom)
                    atBottom = true
                } else if new.isNearBottom != atBottom {
                    atBottom = new.isNearBottom
                }
            }
            .besidePanel(model.controller?.surfaceTree.first { $0.id == model.surface }?.browser, place: place, proxy: proxy)
            .onChange(of: model.blocks.count) { followIfAtBottom(proxy) }
            .onChange(of: model.timeline.live) { followIfAtBottom(proxy) }
            .onChange(of: model.live) { followIfAtBottom(proxy) }
            .onChange(of: model.prompt?.call.id) {
                if calm, model.prompt != nil { proxy.scrollTo(Self.newestID, anchor: .bottom) } else { followIfAtBottom(proxy) }
            }
            .onChange(of: model.calm.ask) {
                if calm { proxy.scrollTo(Self.newestID, anchor: .top) }
            }
            .onChange(of: explainers.scrollRequest) {
                guard let reply = explainers.scrollRequest?.reply else { return }
                atBottom = false
                proxy.scrollTo(calm ? model.calm.item(ofReply: reply) ?? reply : reply, anchor: .top)
            }
            .overlay(alignment: .bottom) {
              VStack(spacing: 8) {
                if !atBottom {
                    Button {
                        proxy.scrollTo(calm ? Self.newestID : Self.bottomID, anchor: .bottom)
                        atBottom = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down").font(.system(size: 11, weight: .semibold))
                            Text("Jump to latest").font(.studio(12, .medium))
                        }
                        .foregroundStyle(StudioColors.ink)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(StudioColors.solid))
                        .overlay(Capsule().stroke(StudioColors.line3, lineWidth: 1))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
                if let shown = explainers.barPage {
                    ExplainerVoiceBar(explainers: explainers, reply: shown.reply, page: shown.page)
                }
              }
              .padding(.bottom, 12)
            }
        }
    }

    /// What Claude asks for, and what it does now.
    @ViewBuilder private var ending: some View {
        if let prompt = model.prompt {
            PromptCardView(prompt: prompt, answered: model.answeredCall == prompt.call.id,
                           answer: { model.answer($0) }, showTerminal: { model.showTerminal() }, model: model)
                .id(prompt.call.id)
                .padding(.top, 20)
        }
        if calm, model.calm.items.contains(where: { if case .work(let work) = $0 { work.live } else { false } }) {
            // The work line says it, at the top of the turn.
            Color.clear.frame(height: 1).id(Self.bottomID)
        } else {
            if !calm, let text = model.live?.text {
                GlanceMarkdown(markdown: text, size: 15, lineSpacing: 4, reading: true, root: context.root, fades: true, open: context.open)
                    .padding(.vertical, 12)
            }
            TimelineLiveLine(live: model.timeline.live, waiting: model.prompt != nil, writing: model.live != nil)
                .padding(.top, 18)
                .frame(minHeight: 24, alignment: .leading)
                .id(Self.bottomID)
        }
    }

    // MARK: The calm page

    private func calmItems(_ items: ArraySlice<CalmTurns.Item>, _ media: [String: [TimelineLayout.MediaPlacement]], ctx: TimelineContext) -> some View {
        let page = model.calm
        return ForEach(items) { item in
            switch item {
            case .block(let block):
                TimelineBlockView(block: block, ctx: ctx).id(block.id)
                mediaRows(media[block.id])
            case .work(let work):
                WorkLine(work: work, now: work.live ? workNow : nil) { model.toggleSteps(work.key) }
            case .answer(let work, let row):
                // Opened, the steps bring their own clips.
                let clips = ((work.open ? [] : work.blocks) + [row?.id].compactMap { $0 }).flatMap { media[$0] ?? [] }
                CalmAnswer(work: work, row: row, live: work.live ? model.live : nil, ctx: ctx) {
                    if row?.id == page.reply, let session = proof.record?.session {
                        CalmPictures(pictures: CalmTurns.pictures(proof.record?.captures ?? [], since: page.since), session: session)
                    }
                    if !clips.isEmpty { VStack(alignment: .leading, spacing: 0) { mediaRows(clips) }.padding(.top, 16) }
                }
            }
        }
    }

    /// What the running tool's words don't say.
    private var workNow: String? {
        model.prompt != nil ? "Waiting for you" : model.live?.isAnswer == true ? "Writing the answer" : nil
    }

    @ViewBuilder private func mediaRows(_ rows: [TimelineLayout.MediaPlacement]?) -> some View {
        ForEach(rows ?? [], id: \.capture.id) { TimelineMediaRow(capture: $0.capture, url: proof.mediaURL($0.capture)) }
    }

    private func followIfAtBottom(_ proxy: ScrollViewProxy) {
        guard atBottom, !calm else { return }
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
    }

    /// Clips and explainers where they happened (Command center): after the block holding the row they follow, or
    /// before every block. Off with the flag.
    private var mediaByBlock: (first: [TimelineLayout.MediaPlacement], after: [String: [TimelineLayout.MediaPlacement]]) {
        guard StudioFeatures.shared.isOn(.commandCenter), let captures = proof.record?.captures, !captures.isEmpty else { return ([], [:]) }
        var blockOfRow: [String: String] = [:]
        for block in model.blocks {
            switch block {
            case .row(let row), .task(let row, _): blockOfRow[row.id] = block.id
            case .group(let id, _, let rows): for row in rows { blockOfRow[row.id] = id }
            }
        }
        var first: [TimelineLayout.MediaPlacement] = [], after: [String: [TimelineLayout.MediaPlacement]] = [:]
        for placement in TimelineLayout.mediaRows(captures: captures, rows: model.timeline.rows) {
            if let row = placement.after {
                // A row that is in no block (the timeline moved on) goes after the last one.
                if let block = blockOfRow[row] ?? model.blocks.last?.id { after[block, default: []].append(placement) } else { first.append(placement) }
            } else {
                first.append(placement)
            }
        }
        return (first, after)
    }

    private var context: TimelineContext {
        let cwd = model.link?.cwd
        return TimelineContext(
            root: cwd,
            liveToolID: model.timeline.live.tool?.id,
            liveSince: model.timeline.live.tool?.since,
            checks: proof.record?.checks ?? [],
            captures: StudioFeatures.shared.isOn(.commandCenter) ? proof.record?.captures ?? [] : [],
            setupExists: proof.setupExists,
            hasPassingRun: proof.hasPassingRun,
            finishedReplies: model.finishedReplies,
            explainers: ExplainerModel.isEnabled ? explainers : nil,
            calm: calm,
            choiceReply: SessionViewModel.hasCalm ? model.choiceReply : nil,
            choose: { [weak model] in _ = model?.send($0) },
            open: { [weak controller = model.controller, surface = model.surface] url in
                Self.openLink(url, window: controller?.window, directory: cwd, terminal: surface)
            },
            openPath: { [weak controller = model.controller] path in
                guard let window = controller?.window ?? NSApp.keyWindow else { return }
                _ = GlanceEditorHost.openFromPane(path, from: window, directory: cwd)
            })
    }

    /// A link in Claude's prose: a pull request or issue (`#12` too) stays in Studio, a web page opens in the Glance
    /// browser, a file path in Razor (or Quick Look for pictures and documents), a folder in Finder.
    @MainActor static func openLink(_ url: URL, window: NSWindow?, directory: String?, terminal: UUID? = nil) {
        let window = window ?? NSApp.keyWindow
        let text = url.absoluteString
        let scheme = url.scheme?.lowercased()
        if scheme == "http" || scheme == "https" {
            switch AutomationLinks.route(text) {
            case .pullRequest, .slack: AutomationLinkOpener.open(text, from: window)
            // GitHub's other pages too: `route` refuses them to an automation, but here the user clicked.
            default: openPage(url, window: window, terminal: terminal)
            }
        } else if case .number(let number) = PullRequestLinks.target(url, repository: "") {
            guard let directory else { return NSSound.beep() }
            Task { [weak window] in
                let repository = await Task.detached { RepositoryFoldersModel.remotes(of: directory)?.first }.value
                guard let repository else { return NSSound.beep() }
                PullRequestWindowController.open(repository: repository, number: number, root: directory, from: window)
            }
        } else if scheme == "mailto" {
            NSWorkspace.shared.open(url)
        } else {
            // A link's path is percent-encoded; `PathLinks` decodes a file URL's itself.
            let path = url.isFileURL ? text : text.removingPercentEncoding ?? text
            if let view = side(window, terminal), GlanceEditorHost.openBeside(path, relativeTo: directory, terminal: view) { return }
            if let window, GlanceEditorHost.openFromPane(path, from: window, directory: directory) { return }
            guard let found = PathLinks.resolve(PathLinks.parse(path).path, relativeTo: directory),
                  FileManager.default.fileExists(atPath: found) else { return NSSound.beep() }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: found)])
        }
    }

    /// The terminal whose side panel a click opens in; nil where there is none.
    @MainActor private static func side(_ window: NSWindow?, _ terminal: UUID?) -> Ghostty.SurfaceView? {
        guard BrowserColumn.isEnabled else { return nil }
        return BrowserColumn.controller(window)?.surfaceTree.first { $0.id == terminal }
    }

    @MainActor private static func openPage(_ url: URL, window: NSWindow?, terminal: UUID?) {
        // Beside the session it was clicked in.
        if let view = side(window, terminal) {
            BrowserColumn.open(url, from: view)
        } else if !StudioFeatures.shared.isOn(.browser) || BrowserTabController.open(url: url, from: window) == nil {
            NSWorkspace.shared.open(url)
        }
    }
}

/// How far the viewport is from the end of the content. Content shorter than the viewport counts as at the bottom.
private struct ScrollMetrics: Equatable {
    var content: CGFloat = 0
    var visibleMaxY: CGFloat = 0
    var container: CGFloat = 0
    var isNearBottom: Bool { content - visibleMaxY <= 48 }
}

/// What the rows need from the view: where the session runs, which tool is running, how links open.
struct TimelineContext {
    var root: String?
    var liveToolID: String?
    var liveSince: Date?
    /// Inside a subagent: no rail, rows sit in the Task's own rule.
    var nested = false
    /// The proof's check runs: a Bash row finds its own by tool call id (`checkRun(forTool:)`).
    var checks: [ProofCheckRun] = []
    /// The proof's captures: a screenshot row finds its own by tool call id and carries its Outcome or Testing tag.
    /// Empty with the command center off.
    var captures: [ProofCapture] = []
    /// The project has a valid proof setup, so a claim that tests pass can be checked against runs.
    var setupExists = false
    var hasPassingRun = false
    /// The prose rows that end a finished turn: they carry the reply's actions.
    var finishedReplies: Set<String> = []
    /// With Explainer mode's feature on: what can turn a reply into a page.
    var explainers: ExplainerModel?
    /// The calm page: a prompt is a small bubble, an answer has a headline.
    var calm = false
    /// The reply whose options are buttons, and what they send.
    var choiceReply: String?
    var choose: (String) -> Void = { _ in }
    let open: (URL) -> Void
    let openPath: (String) -> Void

    /// The run Glance recorded for this tool call (a run's id is its tool call's id), never matched by command text.
    func checkRun(forTool id: String) -> ProofCheckRun? { checks.first { $0.id == id } }
}

// MARK: Blocks

struct TimelineBlockView: View {
    let block: TimelineBlock
    let ctx: TimelineContext

    var body: some View {
        switch block {
        case .row(let row): TimelineRowView(row: row, ctx: ctx)
        case .group(_, let label, let rows): ToolGroupView(label: label, rows: rows, ctx: ctx)
        case .task(let row, let children): TaskBlockView(row: row, children: children, ctx: ctx)
        }
    }
}

/// Reads, searches, fetches and browser steps in a row: one quiet line, opening to what each one was. The pictures they
/// brought back show beside it as thumbnails; a single one shows large, as it's what the steps were for.
private struct ToolGroupView: View {
    let label: String
    let rows: [TimelineRow]
    let ctx: TimelineContext
    @State private var open = false
    private static let thumbs = 3

    var body: some View {
        let pictures = TimelineLayout.pictures(rows)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { open.toggle() } label: {
                    HStack(spacing: 8) {
                        StudioIcon(icon, size: 13)
                        Text(label).font(.studio(12.5)).lineLimit(1).truncationMode(.tail)
                        StudioIcon(open ? .chevronDown : .chevronRight, size: 11).opacity(0.6)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(StudioColors.muted)
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                if pictures.count > 1, !open {
                    if pictures.count > Self.thumbs {
                        Text("+\(pictures.count - Self.thumbs)").font(.studio(12)).foregroundStyle(StudioColors.muted)
                    }
                    // The latest ones, in order.
                    ForEach(Array(pictures.enumerated().suffix(Self.thumbs)), id: \.offset) { _, picture in
                        ImageThumb(image: picture.image, size: .row)
                    }
                }
            }
            if let only = pictures.first, pictures.count == 1, !open {
                ImageThumb(image: only.image, size: .large).padding(.vertical, 6)
                if let tag = AssetGroups.timelineTag(rowID: only.row, captures: ctx.captures) { CaptureTag(group: tag) }
            }
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        Text(Self.detail(row))
                            .font(.studioMono(12)).foregroundStyle(StudioColors.body)
                            .lineLimit(1).truncationMode(.middle)
                            .padding(.leading, 21).padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(Array(TimelineLayout.pictures([row]).enumerated()), id: \.offset) { _, picture in
                            ImageThumb(image: picture.image).padding(.leading, 21).padding(.vertical, 4)
                            if let tag = AssetGroups.timelineTag(rowID: row.id, captures: ctx.captures) {
                                CaptureTag(group: tag).padding(.leading, 21)
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .modifier(StepRail(enabled: !ctx.nested))
        .padding(.vertical, 2)
    }

    private var icon: StudioIcons.Name {
        guard let first = rows.first, case .tool(_, let kind, _, _) = first.kind else { return .docs }
        switch kind {
        case .search: return .search
        case .web, .browser: return .globe
        default: return .docs
        }
    }

    private static func detail(_ row: TimelineRow) -> String {
        guard case .tool(_, let kind, _, _) = row.kind else { return "" }
        return toolDetail(kind)
    }
}

/// A subagent: "Agent · summary" with its own rows under a 2pt rule; collapsed once it has a result.
private struct TaskBlockView: View {
    let row: TimelineRow
    let children: [TimelineBlock]
    let ctx: TimelineContext
    @State private var open: Bool

    init(row: TimelineRow, children: [TimelineBlock], ctx: TimelineContext) {
        self.row = row
        self.children = children
        self.ctx = ctx
        var settled = false
        if case .tool(_, _, let result, _) = row.kind { settled = result != nil }
        _open = State(initialValue: !settled)
    }

    @ViewBuilder var body: some View {
        if case .tool(_, .task(let summary), let result, let denied) = row.kind {
            let running = result == nil && ctx.liveToolID == row.id
            VStack(alignment: .leading, spacing: 0) {
                Button { open.toggle() } label: {
                    HStack(spacing: 8) {
                        StudioIcon(.agents, size: 13).foregroundStyle(StudioColors.muted)
                        Text("Agent · \(summary)").font(.studio(13, .medium)).foregroundStyle(StudioColors.body)
                            .lineLimit(1).truncationMode(.tail)
                        if running { TimelineSpinner() }
                        if denied { DeniedChip() } else if result?.isError == true { FailedMark() }
                        StudioIcon(open ? .chevronDown : .chevronRight, size: 11)
                            .foregroundStyle(StudioColors.muted).opacity(0.6)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                if open, !children.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(children) { TimelineBlockView(block: $0, ctx: nestedContext) }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(StudioColors.line3).frame(width: 2) }
                    .padding(.leading, 2)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var nestedContext: TimelineContext {
        var child = ctx
        child.nested = true
        return child
    }
}

// MARK: Rows

struct TimelineRowView: View {
    let row: TimelineRow
    let ctx: TimelineContext

    var body: some View {
        switch row.kind {
        case .user(let text, let images): UserRow(text: text, images: images, time: row.time, calm: ctx.calm)
        case .prose(let markdown): ProseRow(id: row.id, markdown: markdown, ctx: ctx)
        case .tool(let name, let kind, let result, let denied):
            ToolRow(row: row, name: name, kind: kind, result: result, denied: denied, ctx: ctx)
        case .command(let name, let output): CommandRow(name: name, output: output)
        case .compact: CompactRow()
        }
    }
}

/// The recap a session was started with, folded to one line that opens on a click.
private struct RecapContextRow: View {
    let context: String
    @State private var open = false

    /// The notes and commits in it, not its heading or the "Commits:" label.
    private var items: Int { context.split(separator: "\n").filter { $0.hasPrefix("- ") }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text("Recap as context").font(.studio(12.5, .medium))
                    if items > 0 { Text("\(items) \(items == 1 ? "item" : "items")").font(.studio(12)).foregroundStyle(StudioColors.muted) }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(StudioColors.body)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "expanded" : "collapsed")
            if open {
                Text(context).font(.studio(12.5)).lineSpacing(3).foregroundStyle(StudioColors.muted)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }
}

/// A prompt starts a turn: a card with who and when above it.
private struct UserRow: View {
    let text: String
    let images: [TimelineImage]
    let time: Date?
    var calm = false

    private var parts: (context: String?, typed: String) { RecapText.split(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !calm { Text(caption).font(.studio(11, .medium)).foregroundStyle(StudioColors.muted) }
            VStack(alignment: .leading, spacing: 10) {
                // A session started from a worktree recap carries it ahead of what was typed: one folded line, not a wall.
                if let context = parts.context { RecapContextRow(context: context) }
                if !parts.typed.isEmpty {
                    Text(parts.typed)
                        .font(.studio(calm ? 13.5 : 15)).lineSpacing(calm ? 3 : 9).foregroundStyle(calm ? StudioColors.body : StudioColors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !images.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(images.enumerated()), id: \.offset) { _, image in ImageThumb(image: image) }
                    }
                }
            }
            .frame(maxWidth: calm ? nil : .infinity, alignment: .leading)
            .padding(.horizontal, calm ? 14 : 16).padding(.vertical, calm ? 11 : 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(StudioColors.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(calm ? .clear : StudioColors.line, lineWidth: 1))
            .help(calm ? caption : "")
        }
        .frame(maxWidth: calm ? 580 : .infinity, alignment: calm ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.top, 24).padding(.bottom, calm ? 24 : 4)
        .accessibilityElement(children: .contain)
    }

    private var caption: String {
        guard let time else { return "You" }
        return "You · " + Self.relative.localizedString(for: time, relativeTo: Date())
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()
}

private struct ProseRow: View {
    let id: String
    let markdown: String
    let ctx: TimelineContext

    var body: some View {
        Group {
            if ctx.nested {
                VStack(alignment: .leading, spacing: 0) {
                    GlanceMarkdown(markdown: markdown, size: 15, open: ctx.open)
                    ReplyExtras(markdown: markdown, ctx: ctx)
                }
            } else if ctx.finishedReplies.contains(id) {
                FinishedReply(id: id, markdown: markdown, ctx: ctx)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ReplyProse(id: id, markdown: markdown, ctx: ctx)
                    ReplyExtras(markdown: markdown, ctx: ctx)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }
}

/// A reply with Copy and Explain under it, or its explainer in its place.
private struct FinishedReply<Extras: View>: View {
    let id: String
    let markdown: String
    let ctx: TimelineContext
    /// On the calm page a short first paragraph stands out.
    var headline = false
    /// Claude still writes it.
    var isLive = false
    /// It ended its turn; an interrupted one can only be copied.
    var isWhole = true
    @ViewBuilder var extras: Extras

    var body: some View {
        if let explainers = ctx.explainers {
            ExplainableReply(id: id, markdown: markdown, explainers: explainers, ready: !isLive, canExplain: isLive || isWhole) { prose }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                prose
                ReplyActions(id: id, markdown: markdown, ready: !isLive)
            }
        }
    }

    private var prose: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReplyProse(id: id, markdown: markdown, ctx: ctx, headline: headline, listens: true, isLive: isLive)
            if !isLive {
                ReplyExtras(markdown: markdown, ctx: ctx)
                extras
            }
        }
    }
}

private extension FinishedReply where Extras == EmptyView {
    init(id: String, markdown: String, ctx: TimelineContext) {
        self.init(id: id, markdown: markdown, ctx: ctx) { EmptyView() }
    }
}

/// Claude's words in the reading style; the part Listen reads is lit.
private struct ReplyProse: View {
    let id: String
    let markdown: String
    let ctx: TimelineContext
    var headline = false
    var listens = false
    var isLive = false
    @ObservedObject private var voice = ReplyVoice.shared

    var body: some View {
        GlanceMarkdown(markdown: markdown, size: 15, lineSpacing: 4, reading: true, headline: headline, root: ctx.root,
                       listen: listens ? ListenButton(id: id, markdown: markdown, ready: !isLive) : nil,
                       lit: voice.speaking == id && !id.isEmpty ? voice.part : nil, fades: isLive,
                       hidesSuggestions: ctx.calm && StudioFeatures.shared.tasksOn,
                       choose: ctx.choiceReply == id ? ctx.choose : nil, open: ctx.open)
    }
}

/// Under a reply: the pictures, sounds and videos its text names without a line of their own, and a claim no run backs.
private struct ReplyExtras: View {
    let markdown: String
    let ctx: TimelineContext
    @State private var media: [String] = []
    /// Whether the text says tests pass; read once per text, off the main thread.
    @State private var claimsPass = false

    var body: some View {
        let pictures = media.filter { MediaLinks.kind(of: $0) == .image }
        VStack(alignment: .leading, spacing: 24) {
            ForEach(pictures, id: \.self) { MediaView(path: $0) }
            ForEach([ReplyFile.Kind.sound, .video], id: \.self) { kind in
                let files = media.filter { ReplyFile.kind(ofPath: $0) == kind }
                if !files.isEmpty {
                    ReplyFilesView(files: files.enumerated().map { ($0.offset, ReplyFile(label: "", path: $0.element, note: "", kind: kind)) }, root: ctx.root)
                }
            }
            if claimsPass, ctx.setupExists, !ctx.hasPassingRun { ProofClaimFlag() }
        }
        .padding(.top, media.isEmpty && !(claimsPass && ctx.setupExists && !ctx.hasPassingRun) ? 0 : 20)
        // Before the first draw, so that nothing under it moves.
        .onAppear { look() }
        .onChange(of: markdown) { look() }
        .task(id: markdown) {
            let text = markdown
            let claim = await Task.detached(priority: .utility) { ProofReview.claimsPass(text) }.value
            guard !Task.isCancelled else { return }
            claimsPass = claim
        }
    }

    private func look() {
        let shown = Set(ReplyPart.split(markdown).compactMap { part -> String? in
            if case .file(let file) = part { PathLinks.resolve(PathLinks.parse(file.path).path, relativeTo: ctx.root) } else { nil }
        })
        media = MediaLinks.find(in: markdown, root: ctx.root, home: NSHomeDirectory())
            .filter { !shown.contains($0) && FileManager.default.fileExists(atPath: $0) }
    }
}

/// Claude's last words of a turn, from the first one Claude writes to the finished reply: one view all the way, so nothing is
/// drawn twice. Only this grows while Claude works, and nothing stands under it until it is whole.
struct CalmAnswer<Extras: View>: View {
    let work: CalmTurns.Work
    let row: TimelineRow?
    let live: SessionViewModel.LiveText?
    let ctx: TimelineContext
    @ViewBuilder let extras: Extras

    var body: some View {
        let said: String = if case .prose(let markdown)? = row?.kind { markdown } else { "" }
        let markdown = live?.text ?? said
        if work.live || !markdown.isEmpty {
            FinishedReply(id: row?.id ?? "", markdown: markdown, ctx: ctx, headline: stands(markdown), isLive: work.live,
                          isWhole: row.map { ctx.finishedReplies.contains($0.id) } ?? false) { extras }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 0) { extras }
        }
    }

    /// A lone sentence between two steps is a note, not the answer.
    private func stands(_ markdown: String) -> Bool {
        !work.live || live?.isAnswer == true || Blocks.split(markdown).count > 1
    }
}

private struct CommandRow: View {
    let name: String
    let output: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Ran \(name.hasPrefix("/") ? name : "/" + name)")
                .font(.studio(12.5)).foregroundStyle(StudioColors.muted)
            if let output, !output.isEmpty { ToolOutput(output: output, failed: false, muted: true) }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CompactRow: View {
    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(StudioColors.line).frame(height: 1)
            Text("Context compacted").font(.studio(11, .medium)).foregroundStyle(StudioColors.muted).fixedSize()
            Rectangle().fill(StudioColors.line).frame(height: 1)
        }
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Tool rows

private func toolDetail(_ kind: ToolKind) -> String {
    switch kind {
    case .read(let path), .edit(let path, _), .write(let path, _): path
    case .search(let pattern, let path): path.map { "\(pattern)  in \($0)" } ?? pattern
    case .bash(let command, _): command
    case .task(let text), .web(let text), .other(let text): text
    case .browser(let did, let detail): detail.isEmpty ? did : "\(did) · \(detail)"
    }
}

private struct ToolRow: View {
    let row: TimelineRow
    let name: String
    let kind: ToolKind
    let result: ToolResult?
    let denied: Bool
    let ctx: TimelineContext

    private var running: Bool { result == nil && ctx.liveToolID == row.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch kind {
            case .edit(let path, let diff): EditRow(rowID: row.id, path: path, diff: diff, result: result, denied: denied)
            case .write(let path, let lines):
                WriteRow(path: path, lines: lines, result: result, denied: denied, openPath: ctx.openPath)
            case .bash(let command, let summary):
                BashRow(command: command, summary: summary, result: result, denied: denied,
                        running: running, since: ctx.liveSince, check: ctx.checkRun(forTool: row.id))
            case .browser(let did, let detail):
                GenericToolRow(name: "Browser", detail: detail.isEmpty ? did : "\(did) · \(detail)", result: result,
                               denied: denied, running: running)
            default:
                GenericToolRow(name: name, detail: toolDetail(kind), result: result, denied: denied, running: running)
            }
            if let result, !result.images.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        ForEach(Array(result.images.enumerated()), id: \.offset) { _, image in ImageThumb(image: image) }
                    }
                    if let tag = AssetGroups.timelineTag(rowID: row.id, captures: ctx.captures) { CaptureTag(group: tag) }
                }
                .padding(.vertical, 6)
            }
        }
        .modifier(StepRail(enabled: !ctx.nested, active: running))
        .padding(.vertical, 2)
    }
}

/// `pencil path +N −M`, the diff behind a disclosure.
private struct EditRow: View {
    /// The row's id: a row's diff never changes, so it identifies the content to count.
    let rowID: String
    let path: String
    let diff: [DiffLine]
    let result: ToolResult?
    let denied: Bool
    @State private var open = false
    /// Counted off the main thread; nil until then.
    @State private var counts: (added: Int, removed: Int)?

    private static let cap = 4000

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    StudioIcon(.pencil, size: 13).foregroundStyle(StudioColors.muted)
                    Text(path).font(.studioMono(12)).foregroundStyle(StudioColors.muted)
                        .lineLimit(1).truncationMode(.middle)
                    if let counts {
                        Text("+\(counts.added)").font(.studioMono(12, .medium)).foregroundStyle(StudioColors.ok)
                        Text("−\(counts.removed)").font(.studioMono(12, .medium)).foregroundStyle(StudioColors.danger)
                    }
                    if denied { DeniedChip() } else if result?.isError == true { FailedMark() }
                    StudioIcon(open ? .chevronDown : .chevronRight, size: 11)
                        .foregroundStyle(StudioColors.muted).opacity(0.6)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(counts.map { "Edited \(path), \($0.added) added, \($0.removed) removed" } ?? "Edited \(path)")
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(diff.prefix(Self.cap).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(sign(line.mark)).frame(width: 26)
                                .foregroundStyle(line.mark == .added ? StudioColors.ok
                                                 : line.mark == .removed ? StudioColors.danger : StudioColors.muted)
                            Text(line.text.isEmpty ? " " : line.text).foregroundStyle(StudioColors.ink)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 0)
                        }
                        .font(.studioMono(12))
                        .padding(.trailing, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(line.mark == .added ? StudioColors.okFill
                                    : line.mark == .removed ? StudioColors.dangerFill : Color.clear)
                    }
                    if diff.count > Self.cap {
                        Text("Diff cut — open the file for the rest").font(.studio(11.5))
                            .foregroundStyle(StudioColors.muted).padding(8)
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(StudioColors.chip))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioColors.line, lineWidth: 1))
                .textSelection(.enabled)
                .padding(.top, 2).padding(.bottom, 8)
            }
        }
        .task(id: rowID) {
            let lines = diff
            let result = await Task.detached(priority: .utility) { TimelineLayout.counts(lines) }.value
            guard !Task.isCancelled else { return }
            counts = result
        }
    }

    private func sign(_ mark: DiffLine.Mark) -> String {
        switch mark {
        case .added: "+"
        case .removed: "−"
        case .context: " "
        }
    }
}

private struct WriteRow: View {
    let path: String
    let lines: Int
    let result: ToolResult?
    let denied: Bool
    let openPath: (String) -> Void

    var body: some View {
        HStack(spacing: 8) {
            StudioIcon(.fileNew, size: 13)
            Text("Wrote").font(.studio(13))
            Button { openPath(path) } label: {
                Text(path).font(.studioMono(12)).lineLimit(1).truncationMode(.middle).frame(minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(path)")
            Text("· \(lines) \(lines == 1 ? "line" : "lines")").font(.studio(13))
            if denied { DeniedChip() } else if result?.isError == true { FailedMark() }
            Spacer(minLength: 0)
        }
        .foregroundStyle(StudioColors.muted)
        .frame(minHeight: 28)
    }
}

/// `$ command` with an exit badge. A failure shows the lines that explain it; a success keeps its output collapsed
/// behind the command line (click it to open).
private struct BashRow: View {
    let command: String
    let summary: String?
    let result: ToolResult?
    let denied: Bool
    let running: Bool
    /// When the running tool started, if the transcript said.
    let since: Date?
    /// The check run Glance recorded for this very call, when the command is one of the project's checks.
    var check: ProofCheckRun?
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if collapsible {
                Button { open.toggle() } label: { header.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
                    .help(open ? "Hide output" : "Show output")
                    .accessibilityHint(open ? "Hides the output" : "Shows the output")
            } else {
                header
            }
            if let check, result != nil, !denied, !running { ProofCheckStrip(run: check).padding(.top, 4) }
            if let summary, !summary.isEmpty {
                Text(summary).font(.studio(12)).foregroundStyle(StudioColors.muted).lineLimit(2)
            }
            if let result, !result.output.isEmpty, !collapsible || open {
                ToolOutput(output: result.output, failed: code(result) != 0).padding(.top, 6)
            }
        }
        .padding(.vertical, 4)
    }

    /// A finished, successful command with output.
    private var collapsible: Bool {
        guard let result, !denied, !running, !result.output.isEmpty else { return false }
        return code(result) == 0
    }

    private var header: some View {
            HStack(spacing: 8) {
                StudioIcon(.terminal, size: 13).foregroundStyle(StudioColors.muted)
                (Text("$ ").foregroundStyle(StudioColors.muted) + Text(command).foregroundStyle(StudioColors.ink))
                    .font(.studioMono(12.5, .medium))
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if denied {
                    DeniedChip()
                } else if running {
                    RunningBadge(since: since)
                } else if let result {
                    ExitBadge(code: code(result))
                }
                if collapsible {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering ? StudioColors.ink : StudioColors.muted)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: 14)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 30)
            .accessibilityElement(children: .combine)
    }

    private func code(_ result: ToolResult) -> Int { result.exitCode ?? (result.isError ? 1 : 0) }
}

/// A tool that wasn't folded into a group (it failed, was denied, or has no special row): `name · detail`.
private struct GenericToolRow: View {
    let name: String
    let detail: String
    let result: ToolResult?
    let denied: Bool
    let running: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(detail.isEmpty ? name : "\(name) · \(detail)")
                .font(.studio(13)).foregroundStyle(StudioColors.muted)
                .lineLimit(1).truncationMode(.middle)
            if denied { DeniedChip() } else if result?.isError == true { FailedMark() }
            if running { TimelineSpinner() }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 28)
    }
}

// MARK: Output

/// Command output on a chip: the first lines (for a failure, the lines that explain it and the last few), the rest
/// behind a button; unfolded text stops at 4,000 lines.
private struct ToolOutput: View {
    let output: String
    let failed: Bool
    var muted = false
    @State private var expanded = false
    /// Split and folded off the main thread; nil until then (a cut of the raw text stands in).
    @State private var fold: OutputFold?

    private struct Key: Equatable {
        let output: String
        let failed: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let fold {
                if expanded {
                    box(fold.expanded, scrolls: fold.total > 40)
                    if fold.cut {
                        Text("Output cut — open the terminal for the rest")
                            .font(.studio(11.5)).foregroundStyle(StudioColors.muted)
                    }
                    if fold.label != nil { moreButton("Show less") }
                } else {
                    box(fold.shown, scrolls: false)
                    if let label = fold.label { moreButton(label) }
                }
            } else {
                box(String(output.prefix(400)), scrolls: false)
            }
        }
        .task(id: Key(output: output, failed: failed)) {
            let (text, failed) = (output, failed)
            let folded = await Task.detached(priority: .utility) { OutputFold.make(text, failed: failed) }.value
            // A newer output cancelled this task; its result must not overwrite the newer one.
            guard !Task.isCancelled else { return }
            fold = folded
        }
    }

    private func box(_ text: String, scrolls: Bool) -> some View {
        let content = Text(text)
            .font(.studioMono(12)).lineSpacing(3)
            .foregroundStyle(muted ? StudioColors.muted : StudioColors.body)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
        return Group {
            if scrolls { ScrollView(.vertical) { content }.frame(maxHeight: 520) } else { content }
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(failed ? StudioColors.dangerFill : StudioColors.chip))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(failed ? StudioColors.danger.opacity(0.35) : StudioColors.line2, lineWidth: 1))
    }

    private func moreButton(_ title: String) -> some View {
        Button { expanded.toggle() } label: {
            Text(title).font(.studio(12, .medium)).foregroundStyle(StudioColors.body)
                .padding(.horizontal, 10).frame(minHeight: 28)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(StudioColors.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A command's output ready to show: the folded text, the unfolded text (cut at 4,000 lines), the button's label.
private struct OutputFold: Sendable {
    let total: Int
    let shown: String
    let expanded: String
    let cut: Bool
    let label: String?

    private static let cap = 4000

    nonisolated static func make(_ output: String, failed: Bool) -> OutputFold {
        let text = output.trimmingCharacters(in: .newlines)
        let lines = text.components(separatedBy: "\n")
        let folded = failed ? TimelineLayout.foldFailure(text) : TimelineLayout.fold(text)
        let cut = lines.count > cap
        return OutputFold(total: lines.count, shown: folded.shown,
                          expanded: cut ? lines.prefix(cap).joined(separator: "\n") : text, cut: cut,
                          label: TimelineLayout.expandLabel(total: lines.count, hidden: folded.hidden, failed: failed))
    }
}

// MARK: Small parts

/// The left rail tool rows sit on: a hairline with a dot (teal while the row runs).
private struct StepRail: ViewModifier {
    var enabled = true
    var active = false

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content
                .padding(.leading, 22)
                .background(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(StudioColors.line).frame(width: 1).padding(.leading, 6)
                        Circle().fill(active ? StudioColors.tealFill : StudioColors.background)
                            .overlay(Circle().stroke(active ? StudioColors.tealInk : StudioColors.line3, lineWidth: 1.5))
                            .frame(width: 7, height: 7)
                            .padding(.leading, 3).padding(.top, 11)
                    }
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                }
        } else {
            content
        }
    }
}

private struct ExitBadge: View {
    let code: Int

    var body: some View {
        HStack(spacing: 4) {
            if code != 0 { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
            Text("exit \(code)").font(.studioMono(11, .medium))
        }
        .foregroundStyle(code == 0 ? StudioColors.muted : StudioColors.danger)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .overlay(RoundedRectangle(cornerRadius: 5)
            .stroke(code == 0 ? StudioColors.line3 : StudioColors.danger.opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(code == 0 ? "Exit code 0" : "Failed, exit code \(code)")
    }
}

private struct RunningBadge: View {
    let since: Date?

    var body: some View {
        HStack(spacing: 6) {
            TimelineSpinner()
            if let since {
                SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(elapsed(since: since, now: context.date))
                        .font(.studioMono(11, .medium)).monospacedDigit()
                }
            } else {
                Text("running").font(.studioMono(11, .medium))
            }
        }
        .foregroundStyle(StudioColors.tealInk)
    }
}

private struct DeniedChip: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            Text("Denied").font(.studio(11, .medium))
        }
        .foregroundStyle(StudioColors.danger)
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(Capsule().fill(StudioColors.dangerFill))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Denied")
    }
}

private struct FailedMark: View {
    var body: some View {
        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(StudioColors.danger)
            .accessibilityLabel("Failed")
    }
}

func elapsed(since: Date, now: Date) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(since)))
    return seconds < 60 ? "\(seconds)s" : String(format: "%dm %02ds", seconds / 60, seconds % 60)
}

/// An arc turning while a tool runs; held still with Reduce Motion.
struct TimelineSpinner: View {
    var body: some View {
        Looping(loop: .turn, period: 0.9) {
            Circle().trim(from: 0, to: 0.7)
                .stroke(StudioColors.tealInk, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 11, height: 11)
        }
        .frame(width: 13, height: 13)
        .padding(-1) // its line is as wide as 1 pt outside the circle
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Running")
    }
}

// MARK: Live line

/// Under the last row: what Claude is doing right now, or that it waits for you. Nothing when idle.
private struct TimelineLiveLine: View {
    let live: SessionLive
    let waiting: Bool
    /// The reply being written shows above.
    var writing = false

    @ViewBuilder var body: some View {
        if waiting {
            HStack(spacing: 8) {
                Circle().stroke(StudioColors.amber, lineWidth: 2).frame(width: 8, height: 8)
                Text("Waiting on you").font(.studio(12.5, .medium)).foregroundStyle(StudioColors.amber)
            }
            .accessibilityElement(children: .combine)
        } else if live.working, let tool = live.tool {
            HStack(spacing: 8) {
                TimelineSpinner()
                Text("running").font(.studio(12.5, .medium))
                Text(tool.detail.isEmpty ? tool.name : tool.detail)
                    .font(.studioMono(12)).lineLimit(1).truncationMode(.tail)
                if let since = tool.since {
                    SwiftUI.TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(elapsed(since: since, now: context.date))
                            .font(.studioMono(11)).monospacedDigit().foregroundStyle(StudioColors.muted)
                    }
                }
            }
            .foregroundStyle(StudioColors.tealInk)
            .accessibilityElement(children: .combine)
        } else if live.working {
            HStack(spacing: 8) {
                PulseDot()
                Text(writing ? "Writing" : "Thinking").font(.studio(12.5, .medium)).foregroundStyle(StudioColors.tealInk)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Teal, with a ring that spreads and fades; still with Reduce Motion.
struct PulseDot: View {
    var body: some View {
        Circle().fill(StudioColors.tealInk).frame(width: 8, height: 8).background(PulseRing())
    }
}

/// The ring around an 8 pt dot.
struct PulseRing: View {
    var running = true

    var body: some View {
        Looping(loop: .ripple(to: 2), period: 1.6, running: running) {
            Circle().stroke(StudioColors.tealInk.opacity(0.5), lineWidth: 2).frame(width: 8, height: 8)
        }
        .frame(width: 10, height: 10)
    }
}

// MARK: Pictures and clips

/// Outcome or Testing under a screenshot: the glyph and the word, so the colour is not the only cue.
private struct CaptureTag: View {
    let group: AssetItem.Group

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: group.symbol).font(.system(size: 11, weight: .semibold))
            Text(group.label).font(.studio(11, .semibold))
        }
        .foregroundStyle(group.tint)
        .accessibilityElement(children: .combine)
    }
}

/// A clip or an explainer, in the timeline at the time it was made: its first frame with a play glyph and its length.
/// Click for Quick Look, which plays it.
private struct TimelineMediaRow: View {
    let capture: ProofCapture
    let url: URL
    @State private var frame: CGImage?
    @State private var duration: Double?
    @State private var missing = false

    private var isExplainer: Bool { capture.kind == .explainer }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { QuickLookPreview.shared.show(url.path) } label: {
                ZStack {
                    StudioColors.mediaBack
                    if let frame { Image(decorative: frame, scale: 2).resizable().scaledToFill() }
                    if missing {
                        VStack(spacing: 4) {
                            Image(systemName: "film").font(.system(size: 18))
                            Text("Couldn't load").font(.studio(11, .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.65))
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 13)).foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(StudioColors.mediaScrim.opacity(0.78)))
                    }
                }
                .frame(width: 168, height: 105)
                .overlay(alignment: .bottomTrailing) {
                    if let duration, !missing {
                        Text(String(format: "%d:%02d", Int(duration.rounded()) / 60, Int(duration.rounded()) % 60))
                            .font(.studioMono(11)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(StudioColors.mediaScrim.opacity(0.75)))
                            .padding(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioColors.line3, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(missing)
            .accessibilityLabel("\(isExplainer ? "Video" : "Clip")\(capture.caption.isEmpty ? "" : ": " + capture.caption)")
            .accessibilityHint(missing ? "The file is missing" : "Opens a preview that plays it")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: isExplainer ? "film" : "play.rectangle").font(.system(size: 11, weight: .semibold))
                    Text(isExplainer ? "Video" : "Clip").font(.studio(11, .semibold))
                }
                .foregroundStyle(StudioColors.muted)
                if !capture.caption.isEmpty {
                    Text(capture.caption).font(.studio(12.5, .medium)).foregroundStyle(StudioColors.ink).lineLimit(2)
                }
                if let environment = capture.environment, !environment.isEmpty {
                    Text(environment).font(.studio(11.5)).foregroundStyle(StudioColors.muted).lineLimit(1)
                }
                if let tag = AssetGroups.timelineTag(rowID: capture.id, captures: [capture]) { CaptureTag(group: tag) }
            }
            .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .task(id: url) {
            guard FileManager.default.fileExists(atPath: url.path) else { missing = true; return }
            missing = false
            frame = await VideoThumbnail.image(of: url, maxSide: 336)
            duration = await VideoThumbnail.duration(of: url)
        }
    }
}

/// A picture the user pasted or a tool returned: a 120pt thumbnail (24pt on a folded line, large on its own), click for Quick Look over the window.
private struct ImageThumb: View {
    enum Size { case row, normal, large }

    let image: TimelineImage
    var size = Size.normal
    @State private var picture: NSImage?

    var body: some View {
        Group {
            if let picture {
                Button { preview() } label: {
                    sized(Image(nsImage: picture).resizable())
                        .clipShape(RoundedRectangle(cornerRadius: corner))
                        .overlay(RoundedRectangle(cornerRadius: corner).stroke(StudioColors.line3, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Image")
                .accessibilityHint("Opens a preview")
            } else {
                RoundedRectangle(cornerRadius: corner).fill(StudioColors.chip)
                    .frame(width: size == .row ? 28 : 120, height: size == .row ? 24 : 120)
            }
        }
        .task { picture = NSImage(data: image.data) }
    }

    private var corner: CGFloat { size == .row ? 4 : 8 }

    @ViewBuilder private func sized(_ image: Image) -> some View {
        switch size {
        case .row: image.scaledToFill().frame(width: 28, height: 24, alignment: .top)
        case .normal: image.scaledToFit().frame(height: 120)
        case .large: image.scaledToFit().frame(maxWidth: 420, maxHeight: 360, alignment: .leading)
        }
    }

    /// Quick Look reads files, so the bytes go to a temporary one first.
    private func preview() {
        let ext = image.mediaType.hasSuffix("jpeg") ? "jpg" : String(image.mediaType.split(separator: "/").last ?? "png")
        let folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("glance-session-images")
        let path = (folder as NSString).appendingPathComponent("\(image.data.hashValue.magnitude).\(ext)")
        if !FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? image.data.write(to: URL(fileURLWithPath: path))
        }
        QuickLookPreview.shared.show(path)
    }
}

/// A local picture Claude's reply mentions, up to 280pt high.
private struct MediaView: View {
    let path: String
    @State private var picture: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let picture {
                Button { QuickLookPreview.shared.show(path) } label: {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(StudioColors.line3, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel((path as NSString).lastPathComponent)
            } else {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioColors.card).frame(width: 200, height: 120)
            }
            Text((path as NSString).lastPathComponent).font(.studio(12.5)).foregroundStyle(StudioColors.muted)
                .lineLimit(1).truncationMode(.middle)
        }
        .task {
            guard picture == nil else { return }
            let path = path
            picture = await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
                DispatchQueue.global(qos: .utility).async { continuation.resume(returning: NSImage(contentsOfFile: path)) }
            }
        }
    }
}
