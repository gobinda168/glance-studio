import AppKit
import GlanceCore
import GlanceKit
import SwiftUI

/// Markdown as the PR pages and the Glance session view show it (a description, a comment, Claude's read): HTML
/// comments out (`MarkdownComments`), blocks from `Blocks.split`, headings sized by level, task lists as boxes, inline
/// styles from `AttributedString(markdown:)`, fenced code highlighted with a Copy button (`CodeBlockView`), tables in
/// columns, `#N` made links. Every link goes to `open`, which keeps this repository's pull requests and issues in Glance.
struct GlanceMarkdown: View {
    let markdown: String
    var size: CGFloat = 15
    var color: Color = StudioColors.body
    /// Extra space between wrapped lines of paragraphs; `size * 0.6` when nil.
    var lineSpacing: CGFloat?
    /// The same for list items and quotes; follows `lineSpacing` when nil.
    var listLineSpacing: CGFloat?
    /// Claude's replies in the session view: one reading measure, more air, the files they name as rows and players. PR
    /// pages keep the plain style.
    var reading = false
    /// An answer on the calm page: a short first paragraph stands out.
    var headline = false
    /// A Markdown file in the side panel: the reading style with a document's headings and plain tables.
    var isDocument = false
    /// Where a relative path starts.
    var root: String?
    /// The files the whole text names, for a part of it.
    var links: [String: URL]?
    /// The Listen button, in line with the first part. Its room is kept while it is hidden.
    var listen: ListenButton?
    /// The part (`ReplyPart`) Listen reads now.
    var lit: Int?
    /// Claude is still writing this: what is new fades in.
    var fades = false
    /// The calm page shows them as rows of their own.
    var hidesSuggestions = false
    /// Sends one of the reply's options as the user's answer; nil where they can't be clicked.
    var choose: ((String) -> Void)?
    /// nil where links don't open.
    var open: ((URL) -> Void)?
    @State private var id = UUID()
    @Environment(\.readingPlace) private var place

    /// The calm page's column, and its text: about 75 characters.
    static let measure: CGFloat = 760
    static let textMeasure: CGFloat = 640

    var body: some View {
        let plain = MarkdownComments.strip(markdown), text = isDocument ? plain : PullRequestLinks.autolink(plain)
        Group {
            if reading {
                readingBody(ReplySection.split(text, hidesSuggestions: hidesSuggestions))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(Blocks.split(text).enumerated()), id: \.offset) { view(for: $1) }
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            open?(url)
            return .handled
        })
        .textSelection(.enabled)
    }

    /// The reading style's lines keep their height at the top and the bottom of a paragraph too.
    private var halfLeading: CGFloat { reading ? (lineSpacing ?? 0) / 2 : 0 }

    private func readingBody(_ sections: [ReplySection]) -> some View {
        let pieces = ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                Group {
                    if index == 0, let listen {
                        // The ideal width is where the button has room for its word.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 20) { placed(section).piece(section, isFirst: true); listen }
                                .frame(minWidth: 0, idealWidth: 440, maxWidth: .infinity)
                            HStack(alignment: .top, spacing: 20) { placed(section).piece(section, isFirst: true); listen.short }
                        }
                    } else {
                        placed(section).piece(section, isFirst: index == 0)
                    }
                }
                .modifier(FadeIn(on: fades))
                .modifier(Placed(mark: .init(reply: id, part: section.id), place: place))
                .padding(.top, index == 0 ? 0 : section.gap(after: sections[index - 1], inDocument: isDocument))
        }
        // A document can be long.
        return Group {
            if isDocument { LazyVStack(alignment: .leading, spacing: 0) { pieces } } else { VStack(alignment: .leading, spacing: 0) { pieces } }
        }
    }

    /// This text, whose links say where they stood before they open.
    private func placed(_ section: ReplySection) -> GlanceMarkdown {
        guard let open, let place else { return self }
        let mark = ReadingPlace.Mark(reply: id, part: section.id)
        var copy = self
        copy.open = { place.click(mark, $0); open($0) }
        return copy
    }

    /// Text is held to the measure; drawings, code, tables and files keep the column.
    @ViewBuilder private func piece(_ section: ReplySection, isFirst: Bool) -> some View {
        switch section {
        case .block(let index, let block):
            Group {
                if isFirst, headline, CalmTurns.hasHeadline([block]) {
                    Balanced {
                        LinkedText(string: inline(block.markdown, size: 22, boldRuns: false), open: open)
                            .font(.studio(22, .semibold)).kerning(-0.26)
                            .foregroundStyle(StudioColors.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityAddTraits(.isHeader)
                } else {
                    view(for: block)
                }
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(index == lit ? StudioColors.coral.opacity(0.12) : .clear).padding(-6))
            .animation(.easeOut(duration: 0.2), value: index == lit)
            .frame(maxWidth: section.isText ? Self.textMeasure : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .files(let files):
            ReplyFilesView(files: files, root: root, lit: lit, open: open).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block.kind {
        case .heading:
            let level = block.markdown.prefix(while: { $0 == "#" }).count
            let heading = isDocument ? (level == 1 ? 21 : 17) : size + (level == 1 ? 5 : level == 2 ? 3 : level == 3 ? 1.5 : 0.5)
            let words = LinkedText(string: inline(String(block.markdown.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces), size: heading, boldRuns: false), open: open)
                .font(.studio(heading, reading ? .semibold : .bold))
                .foregroundStyle(StudioColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            if isDocument { Balanced { words.kerning(level == 1 ? -0.25 : 0).lineSpacing(level == 1 ? 0.5 : 0.85) }.padding(.vertical, heading * 0.025).accessibilityAddTraits(.isHeader) } else { words }
        case .paragraph:
            LinkedText(string: inline(block.markdown), open: open)
                .font(.studio(size))
                .foregroundStyle(color)
                .lineSpacing(lineSpacing ?? size * 0.6)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, halfLeading)
        case .list:
            let items = MarkdownList.items(block.markdown)
            // Numbers of different widths, their words in one line.
            let numbers = CGFloat(items.filter { $0.marker != "•" }.map(\.marker.count).max() ?? 0) * size * 0.52
            VStack(alignment: .leading, spacing: reading && !isDocument ? 6 : 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let done = item.done {
                            Image(systemName: done ? "checkmark.square.fill" : "square")
                                .font(.system(size: size - 1))
                                .foregroundStyle(done ? StudioColors.ink : StudioColors.muted)
                                .accessibilityLabel(done ? "Done" : "To do")
                        } else if reading, item.marker == "•" {
                            Circle().fill(StudioColors.muted).frame(width: 5, height: 5)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2.5 }
                                .frame(width: 10, alignment: .leading)
                        } else {
                            Text(item.marker).font(.studio(size)).foregroundStyle(StudioColors.muted)
                                .frame(minWidth: item.marker == "•" ? nil : numbers, alignment: .leading)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            LinkedText(string: inline(item.text), open: open)
                                .font(.studio(size))
                                .foregroundStyle(color)
                                .lineSpacing(listLineSpacing ?? lineSpacing ?? size * 0.6)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, halfLeading)
                            if !item.rest.isEmpty { nested(item.rest, color: color) }
                        }
                    }
                    .padding(.leading, CGFloat(item.depth) * 16)
                }
            }
        case .quote:
            nested(block.markdown.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingPrefix(#/ *> ?/#) }.joined(separator: "\n"), color: StudioColors.muted)
                .padding(.leading, 13)
                .overlay(alignment: .leading) { Rectangle().fill(StudioColors.line3).frame(width: 3) }
        case .code:
            if block.lang == "flow", let flow = ReplyFlow(block.markdown) {
                ReplyFlowView(flow: flow)
            } else if block.lang == "options", let options = ReplyOptions(block.markdown) {
                ReplyOptionsView(options: options, choose: choose)
            } else if block.lang == "suggest" {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(TaskSuggestion.lines(block.markdown).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            StudioIcon(.idea, size: 13).foregroundStyle(StudioColors.coralInk)
                            (Text(line.title).font(.studio(size - 1.5, .medium)).foregroundColor(StudioColors.ink)
                                + Text(line.why.isEmpty ? "" : "  " + line.why).font(.studio(size - 1.5)).foregroundColor(StudioColors.muted))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                CodeBlockView(code: block.markdown, lang: block.lang)
            }
        case .mermaid:
            if reading {
                DiagramBlock(code: block.markdown).id(block.markdown)
            } else {
                CodeBlockView(code: block.markdown, lang: "mermaid")
            }
        case .table:
            if let table = MarkdownTable(block.markdown) {
                MarkdownTableView(table: table, isPlain: isDocument) { text, header in
                    LinkedText(string: inline(text, size: header && !isDocument ? size - 2.5 : isDocument ? size - 1 : size - 1.5, boldRuns: !header), open: open)
                        .font(.studio(header && !isDocument ? size - 2.5 : isDocument ? size - 1 : size - 1.5, header ? (isDocument ? .medium : .semibold) : .regular))
                        .foregroundStyle(header ? StudioColors.muted : color)
                        .lineSpacing(isDocument ? 4 : 3)
                }
            } else {
                CodeBlockView(code: block.markdown, lang: "table")
            }
        case .rule:
            Rectangle().fill(StudioColors.line).frame(height: 1)
        }
    }

    /// Markdown inside a block: under a list item's text, or in a quote.
    private func nested(_ markdown: String, color: Color) -> some View {
        GlanceMarkdown(markdown: markdown, size: size, color: color, lineSpacing: lineSpacing,
                       listLineSpacing: listLineSpacing ?? lineSpacing, isDocument: isDocument, links: found, open: open)
    }

    /// Where the files this text names are; replies only.
    private var found: [String: URL] { links ?? (reading && !isDocument && open != nil ? ReplyLinks.find(in: markdown, root: root) : [:]) }

    /// Inline Markdown: bold, italics and links from the text; code spans in JetBrains Mono on a chip; links coral. Bold
    /// runs set the semibold face themselves: SwiftUI's own bold does nothing to a variable font fixed at one weight.
    private func inline(_ text: String, size: CGFloat? = nil, boldRuns: Bool = true) -> AttributedString {
        let size = size ?? self.size
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        // A document's lines end where its writer's editor did; two spaces end one on purpose.
        let text = isDocument ? text.replacingOccurrences(of: #"(?<! {2}|\\)\n *"#, with: " ", options: .regularExpression) : text
        var string = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        if open != nil, !isDocument, reading || links != nil { ReplyLinks.mark(&string, with: found) }
        if boldRuns {
            let bold = string.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }.map(\.range)
            for range in bold {
                string[range].font = .studio(size, .semibold)
                if reading { string[range].foregroundColor = StudioColors.ink }
            }
        }
        let code = string.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map(\.range)
        for range in code {
            string[range].font = .studioMono(size - 1.5)
            string[range].foregroundColor = StudioColors.ink
            // The reading style draws a rounded chip; this makes its room, and the letters stay as they are.
            if reading {
                let last = string.index(beforeCharacter: range.upperBound)
                string[last..<range.upperBound].kern = LinkedText.chipPadding
                if range.lowerBound > string.startIndex {
                    string[string.index(beforeCharacter: range.lowerBound)..<range.lowerBound].kern = LinkedText.chipPadding
                }
            } else {
                string[range].backgroundColor = StudioColors.chip
            }
        }
        let links = string.runs.filter { $0.link != nil }.map(\.range)
        for range in links {
            string[range].foregroundColor = StudioColors.coralInk
        }
        return string
    }
}

/// A reply cut for the reading style: its blocks, and the files that stand together. `id` is the first part's place in the
/// reply, which is also what Listen counts by.
enum ReplySection: Identifiable {
    case block(Int, Block)
    case files([(index: Int, file: ReplyFile)])

    static func split(_ markdown: String, hidesSuggestions: Bool) -> [ReplySection] {
        var sections: [ReplySection] = []
        for (index, part) in ReplyPart.split(markdown).enumerated() {
            switch part {
            case .block(let block): if !(hidesSuggestions && block.lang == "suggest") { sections.append(.block(index, block)) }
            case .file(let file):
                if case .files(let files)? = sections.last, files[0].file.kind == file.kind {
                    sections[sections.count - 1] = .files(files + [(index, file)])
                } else {
                    sections.append(.files([(index, file)]))
                }
            }
        }
        return sections
    }

    var id: Int {
        switch self {
        case .block(let index, _): index
        case .files(let files): files[0].index
        }
    }

    var isText: Bool {
        guard case .block(_, let block) = self else { return false }
        return switch block.kind {
        case .heading, .paragraph, .list, .quote: true
        case .code, .mermaid, .table, .rule: false
        }
    }

    private var fileKind: ReplyFile.Kind? { if case .files(let files) = self { files[0].file.kind } else { nil } }
    var isHeading: Bool { if case .block(_, let block) = self { block.kind == .heading } else { false } }

    func gap(after before: ReplySection, inDocument: Bool) -> CGFloat {
        if inDocument { return isHeading ? 28 : before.isHeading ? 8 : 12 }
        // A row brings air of its own.
        if fileKind == .sound || fileKind == .document { return 12 }
        if isHeading { return 24 }
        if before.isHeading { return isText ? 8 : 12 }
        if before.fileKind == .document { return 14 }
        return isText && before.isText ? 12 : 24
    }
}

/// Reads the answer aloud. Its place is there from the start, so it arrives without moving the headline.
struct ListenButton: View {
    let id: String
    let markdown: String
    /// The answer is finished.
    let ready: Bool
    fileprivate var isShort = false
    @ObservedObject private var voice = ReplyVoice.shared
    @State private var hovering = false

    init(id: String, markdown: String, ready: Bool) {
        self.id = id
        self.markdown = markdown
        self.ready = ready
    }

    fileprivate var short: ListenButton { var copy = self; copy.isShort = true; return copy }

    var body: some View {
        let mine = voice.speaking == id, reading = mine && !voice.isPaused
        Button { voice.toggle(id: id, markdown: markdown) } label: {
            HStack(spacing: 7) {
                StudioIcon(reading ? .pause : .speaker, size: reading ? 15 : 14).foregroundStyle(StudioColors.coralInk)
                if !isShort { Text(reading ? "Pause" : "Listen").font(.studio(12.5, .medium)).foregroundStyle(StudioColors.ink) }
            }
            .frame(width: isShort ? 32 : 84, height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(mine ? StudioColors.coral.opacity(0.16) : hovering ? StudioColors.line3 : StudioColors.chip))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(ReplyVoice.isGlanceVoice ? "Read it aloud in the Glance Voice" : "Read it aloud")
        .accessibilityLabel(reading ? "Pause" : "Listen")
        .padding(.top, 1)
        .opacity(ready ? 1 : 0).allowsHitTesting(ready).accessibilityHidden(!ready)
        .animation(.easeOut(duration: 0.16), value: ready)
        .animation(.easeOut(duration: 0.16), value: hovering)
    }
}

/// A part that can be scrolled back to where it stood.
private struct Placed: ViewModifier {
    let mark: ReadingPlace.Mark
    let place: ReadingPlace?

    func body(content: Content) -> some View {
        content.id(mark)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { place?.frames[mark] = $0 }
            .onDisappear { place?.frames[mark] = nil }
    }
}

/// What Claude has just written arrives softly; what was there before shows at once.
private struct FadeIn: ViewModifier {
    @State private var shown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(on: Bool) { _shown = State(initialValue: !on) }

    func body(content: Content) -> some View {
        content.opacity(shown || reduceMotion ? 1 : 0)
            .onAppear { if !shown { withAnimation(.easeOut(duration: 0.16)) { shown = true } } }
    }
}

/// A Mermaid diagram, drawn; its code when it can't be.
private struct DiagramBlock: View {
    let code: String
    @State private var failed = false

    var body: some View {
        if failed {
            CodeBlockView(code: code, lang: "mermaid")
        } else {
            MermaidView(code: code) { if $0 != nil { failed = true } }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(StudioColors.card))
        }
    }
}

/// A fenced code block: language label, Copy, JetBrains Mono 12.5 with SyntaxHighlight colours, scrolls sideways.
struct CodeBlockView: View {
    let code: String
    let lang: String?
    @State private var copied = false
    /// Bumped on each copy, so an older "Copied" reset can't clear a newer one.
    @State private var copyCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang ?? "code").font(.studioMono(11)).foregroundStyle(StudioColors.muted)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    copyCount += 1
                    let count = copyCount
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copyCount == count { copied = false } }
                } label: {
                    Text(copied ? "Copied" : "Copy").font(.studio(11.5, .medium)).foregroundStyle(StudioColors.body)
                        .frame(minWidth: 44, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.top, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(highlighted)
                    .font(.studioMono(12.5)).lineSpacing(3).foregroundStyle(StudioColors.ink).textSelection(.enabled)
                    .fixedSize()
                    .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 2)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(StudioColors.chip))
    }

    /// The code coloured a line at a time (the highlighter reads one line on its own, so a stray quote can't colour
    /// the lines after it), joined into one selectable text.
    private var highlighted: AttributedString {
        let language = lang.flatMap { SyntaxHighlight.Language(fence: $0) }
        var result = AttributedString()
        for (index, line) in code.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { result += AttributedString("\n") }
            result += DiffColors.code(String(line), language: language)
        }
        return result
    }
}
