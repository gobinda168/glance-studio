import AppKit
import GlanceCore
import SwiftUI

/// The browser column (spec 2026-11-24-browser-column-design.md §1): a tab strip with +, a slim bar (back,
/// forward, reload, the address field, the menu), and the selected tab's page or New Tab. Layout and values from the signed-off
/// replica (design-system/glance/prototype/browsercol.{js,css}).
struct BrowserColumnView: View {
    @ObservedObject var model: BrowserColumnModel

    var body: some View {
        VStack(spacing: 0) {
            if BrowserColumn.hasSideChat {
                SegmentedTabs(items: [SegmentItem(value: BrowserColumnModel.Half.browser, title: "Browser", count: nil), SegmentItem(value: .sideChat, title: "Side chat", count: nil)],
                              selection: $model.half, small: true)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { TopBarButton(icon: .close, label: "Close Column", key: "⌥⌘O", iconSize: 13) { BrowserColumn.set(false, model) } }
                    .padding(8)
                Rectangle().fill(StudioColors.line2).frame(height: 1)
            }
            if BrowserColumn.hasSideChat, model.half == .sideChat { SideChatView(column: model, side: model.side) } else { browser }
        }
        .background(StudioColors.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.half == .sideChat ? "Side chat" : "Browser column")
    }

    private var browser: some View {
        VStack(spacing: 0) {
            ColumnTabStrip(model: model)
            Rectangle().fill(StudioColors.line2).frame(height: 1)
            ColumnBar(model: model, tab: model.selected)
            Rectangle().fill(StudioColors.line2).frame(height: 1)
            ColumnContent(model: model, tab: model.selected)
                .overlay {
                    if case .working = model.claude {
                        Rectangle().strokeBorder(StudioColors.coral.opacity(0.55), lineWidth: 2)
                            .shadow(color: StudioColors.coral.opacity(0.5), radius: 14).clipped()
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            if model.claude != .idle { ColumnClaudeBar(model: model) }
        }
        .onAppear { model.shown() }
        .onDisappear { model.hidden() }
        .sheet(isPresented: $model.importing) { ImportSignInsSheet { model.importing = false } }
    }
}

/// "Claude is working · Stop", then "You stopped Claude in this column" until the user lets it continue.
private struct ColumnClaudeBar: View {
    @ObservedObject var model: BrowserColumnModel

    var body: some View {
        HStack(spacing: 8) {
            if case .working(let what) = model.claude {
                Circle().fill(StudioColors.coral).frame(width: 7, height: 7)
                Text("Claude is working").font(.studio(12.5, .medium)).foregroundStyle(StudioColors.ink)
                Text(what).font(.studioMono(11.5)).foregroundStyle(StudioColors.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                StudioButton(title: "Stop", height: 24) { model.stopClaude() }
            } else {
                Text("You stopped Claude in this column").font(.studio(12.5)).foregroundStyle(StudioColors.body).lineLimit(1)
                Spacer(minLength: 8)
                StudioButton(title: "Let Claude Continue", height: 24) { model.letClaudeContinue() }
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).frame(height: 36)
        .background(StudioColors.card)
        .overlay(alignment: .top) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
    }
}

private struct ColumnBar: View {
    @ObservedObject var model: BrowserColumnModel
    @ObservedObject var tab: ColumnTab

    var body: some View { Row(model: model, tab: tab, state: tab.state) }

    private struct Row: View {
        @ObservedObject var model: BrowserColumnModel
        let tab: ColumnTab
        @ObservedObject var state: WebViewState

        var body: some View {
            HStack(spacing: 2) {
                TopBarButton(icon: .chevronLeft, label: "Back", enabled: state.canGoBack, iconSize: 14) { model.webView?.goBack() }
                TopBarButton(icon: .chevronRight, label: "Forward", enabled: state.canGoForward, iconSize: 14) { model.webView?.goForward() }
                TopBarButton(icon: state.isLoading ? .close : .refresh, label: state.isLoading ? "Stop" : "Reload",
                             enabled: tab.page != nil || tab.file != nil, iconSize: 14) {
                    if let file = tab.file { file.reload() } else if state.isLoading { model.webView?.stopLoading() } else { model.webView?.reload() }
                }
                if let file = tab.file {
                    // A page from disk may have gone on to another one of its folder.
                    let path = state.url?.path ?? file.path
                    FileAddress(folder: file.folder, path: path).padding(.horizontal, 4)
                    if PanelFile.isEditable(path), !file.isGone {
                        StudioButton(title: "Edit", style: .soft, height: 28) {
                            guard let window = model.window else { return }
                            _ = GlanceEditorHost.openFromPane(path, from: window, directory: nil)
                        }
                        .help("Edit in Razor Code").padding(.trailing, 2)
                    }
                } else {
                    AddressBar(controller: model, state: state).padding(.horizontal, 4)
                    if #available(macOS 15.4, *) { ExtensionsMenu(model: model) }
                }
                Menu {
                    if let file = tab.file {
                        FileMenuItems(url: state.url ?? file.url)
                        Divider()
                    } else {
                        Button("Open in Browser Tab") {
                            if let url = tab.url { _ = BrowserTabController.open(url: url, from: model.window) }
                        }.disabled(tab.url == nil)
                        Button("Copy Link") {
                            guard let url = tab.url else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(url.absoluteString, forType: .string)
                        }.disabled(tab.url == nil)
                        Divider()
                        Button("Import Sign-ins…") { model.importing = true }
                    }
                    Button("Close Column") { BrowserColumn.set(false, model) }
                } label: { StudioIcon(.more, size: 14).foregroundStyle(StudioColors.muted).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    // The borderless style shows only text and images, so not this icon.
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help("More").accessibilityLabel("More")
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
    }
}

private struct ColumnTabStrip: View {
    @ObservedObject var model: BrowserColumnModel

    var body: some View {
        ScrollViewReader { strip in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.tabs) { tab in
                        ColumnTabChip(tab: tab, state: tab.state, selected: tab.id == model.selectedID,
                                      closable: model.tabs.count > 1,
                                      select: { model.select(tab.id) }, close: { model.close(tab.id) })
                    }
                    TopBarButton(icon: .plus, label: "New Tab", iconSize: 12, side: 24) { model.newTab() }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
            }
            .onAppear { strip.scrollTo(model.selectedID) }
            .onChange(of: model.selectedID) { strip.scrollTo(model.selectedID) }
        }
    }
}

private struct ColumnTabChip: View {
    let tab: ColumnTab
    @ObservedObject var state: WebViewState
    let selected: Bool
    let closable: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            StudioIcon(icon, size: 12).foregroundStyle(selected ? StudioColors.ink : StudioColors.muted)
            Group {
                if let url = tab.url, url.isFileURL {
                    AtMost(width: closable && (hovering || selected) ? 114 : 136) { FileNameText(name: tab.title) }
                } else {
                    Text(tab.title).lineLimit(1).truncationMode(.tail)
                }
            }
            .font(.studio(11.5, selected ? .medium : .regular))
            .foregroundStyle(selected ? StudioColors.ink : StudioColors.muted)
            if closable && (hovering || selected) {
                // Without the shape only the ×'s thin strokes take the click, and the rest selects the tab.
                Button(action: close) {
                    StudioIcon(.close, size: 10).frame(width: 16, height: 16).contentShape(Rectangle())
                }
                    .buttonStyle(.plain).foregroundStyle(StudioColors.muted)
                    .accessibilityLabel("Close \(tab.title)")
            }
        }
        .padding(.leading, 8).padding(.trailing, 6).frame(height: 24).frame(maxWidth: 168)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(selected ? StudioColors.card : hovering ? StudioColors.hover : .clear))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(selected ? StudioColors.line : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private var icon: StudioIcons.Name {
        guard let url = tab.url, url.isFileURL else { return .globe }
        return switch PanelFile(path: url.path) {
        case .web: .globe
        case .pdf, .markdown: .docs
        case .video: .film
        case .quickLook, nil: .file
        }
    }
}

private struct ColumnContent: View {
    @ObservedObject var model: BrowserColumnModel
    @ObservedObject var tab: ColumnTab

    var body: some View {
        if let file = tab.file {
            ColumnFileView(model: model, tab: tab, file: file).id(ObjectIdentifier(file))
        } else if let page = tab.page {
            ColumnPage(page: page)
        } else {
            ColumnStart(model: model)
        }
    }
}

struct ColumnPage: View {
    @ObservedObject var page: WebPage

    var body: some View {
        WebViewHost(view: page.webView)
            .overlay {
                if let error = page.loadError {
                    LoadErrorView(error: error, retry: { page.restart() },
                                  back: page.webView.canGoBack ? { [weak page] in _ = page?.webView.goBack() } : nil,
                                  continueAnyway: error.certificate && BrowserURL.isLocal(error.url)
                                      ? { [weak page] in page?.continueAnyway() } : nil)
                } else if page.stopped {
                    ColumnStopped(restart: page.restart)
                }
            }
            .overlay(alignment: .bottom) { DownloadErrorLine(message: $page.downloadError) }
    }
}

/// "This page stopped." with Reload (the Browser tab's StoppedView is private to its file).
private struct ColumnStopped: View {
    let restart: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("This page stopped.").font(.studio(13, .semibold)).foregroundStyle(StudioColors.ink)
            StudioButton(title: "Reload", style: .primary, action: restart)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioColors.background)
    }
}

/// New Tab in the column: the pages visited last with the import offer above them until the first import.
private struct ColumnStart: View {
    @ObservedObject var model: BrowserColumnModel
    @State private var recent: [GlanceCore.HistoryEntry] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if SignInImport.last == nil { offer }
                Text("Recent").font(.studio(11, .semibold)).foregroundStyle(StudioColors.muted)
                    .padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 6)
                ForEach(recent, id: \.url) { entry in
                    Button { model.go(entry.url) } label: {
                        HStack(spacing: 10) {
                            StudioIcon(.globe, size: 14).foregroundStyle(StudioColors.muted)
                            Text(entry.title.isEmpty ? BrowserURL.displayHost(entry.url) : entry.title).font(.studio(13))
                                .foregroundStyle(StudioColors.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(BrowserURL.displayHost(entry.url)).font(.studioMono(11.5)).foregroundStyle(StudioColors.muted)
                        }
                        .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 520).padding(.horizontal, 20).frame(maxWidth: .infinity)
        }
        .task { recent = await BrowserData.recent(limit: 6) }
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Stay signed in").font(.studio(14, .semibold)).foregroundStyle(StudioColors.ink)
            Text("Bring your sign-ins from Chrome, so GitHub, Jira and the rest open signed in here.")
                .font(.studio(13)).foregroundStyle(StudioColors.body).fixedSize(horizontal: false, vertical: true)
            StudioButton(title: "Import Sign-ins…", style: .primary) { model.importing = true }.padding(.top, 4)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(StudioColors.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(StudioColors.line, lineWidth: 1))
        .padding(.top, 20)
    }
}

extension View {
    /// The column's width from the model, with a grip on its left edge to drag it (double-click resets to 42%). In
    /// overlay mode it also casts a shadow over the terminal.
    func browserColumnWidth(model: BrowserColumnModel, space: CGFloat, overlay: Bool) -> some View {
        modifier(ColumnWidth(model: model, space: space, overlay: overlay))
    }
}

private struct ColumnWidth: ViewModifier {
    @ObservedObject var model: BrowserColumnModel
    let space: CGFloat
    let overlay: Bool
    @State private var start: Double?
    @State private var hovering = false

    func body(content: Content) -> some View {
        let width = BrowserColumnLayout.width(saved: model.savedWidth, space: Double(space))
        content
            .frame(width: CGFloat(width))
            .overlay(alignment: .leading) { Rectangle().fill(overlay ? StudioColors.line3 : StudioColors.line).frame(width: 1) }
            .overlay(alignment: .leading) { grip(width) }
            .shadow(color: .black.opacity(overlay ? 0.22 : 0), radius: overlay ? 18 : 0, x: -4)
    }

    private func grip(_ width: Double) -> some View {
        Rectangle()
            .fill(hovering || start != nil ? StudioColors.coral : .clear)
            .frame(width: 2).frame(width: 9)
            .overlay(EdgeGrip(
                onDrag: { moved in
                    let from = start ?? width
                    start = from
                    model.savedWidth = BrowserColumnLayout.width(saved: from - Double(moved), space: Double(space))
                },
                onEnd: { start = nil; model.window?.invalidateRestorableState() },
                onDoubleClick: { model.savedWidth = nil }))
            .offset(x: -4)
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .accessibilityLabel("Resize the browser column")
    }
}
