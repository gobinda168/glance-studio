import AppKit
import GlanceCore
import Security
import SwiftUI
import WebKit

/// Browser extensions in the Browser and its column (a password manager, above all), through WebKit's own extension
/// support. They come from installed Mac apps that carry a Safari extension, run from the app, so they update with it;
/// builds made for Chrome load here but can't fill pages. Claude's `web_*` tools never reach an extension: they work on
/// http(s) pages only (`WebTools.isWeb`).
///
/// shortcut: an extension's native half (1Password's link to its app, Touch ID) gets no answer but the few in
/// `sendMessage`; WebKit gives other apps no way to run it.
@available(macOS 15.4, *)
@MainActor
final class BrowserExtensions: NSObject, ObservableObject {
    static let shared = BrowserExtensions()

    /// An added extension: `id` names its storage, so what it saved is there after a relaunch.
    struct Added: Codable, Identifiable {
        let id: String
        let name: String
        /// Its .appex, inside the app.
        let path: String
        /// Who signed it when the user agreed; another signer doesn't run.
        let team: String
    }

    private struct Problem: LocalizedError { let errorDescription: String? }

    let controller: WKWebExtensionController
    @Published private(set) var added: [Added] = []
    @Published private(set) var problem: String?
    private var contexts: [String: WKWebExtensionContext] = [:]
    private struct Weak { weak var page: WebPage? }
    /// Oldest first. Weak: a page dropped without close() must still go away.
    private var open: [Weak] = []
    private var pages: [WebPage] { open.compactMap(\.page) }
    /// The page an extension's button was last pressed on.
    private weak var front: WebPage?
    private weak var anchor: NSView?

    private static let key = "browserExtensions"

    private override init() {
        let configuration = WKWebExtensionController.Configuration(identifier: BrowserData.dataStoreID)
        configuration.defaultWebsiteDataStore = BrowserData.dataStore
        // Extensions tell browsers apart by the user agent, and Bitwarden stops at one it doesn't know.
        let web = WKWebViewConfiguration()
        web.applicationNameForUserAgent = StudioWebView.safariApplicationName
        configuration.webViewConfiguration = web
        controller = WKWebExtensionController(configuration: configuration)
        super.init()
        controller.delegate = self
        added = BrowserData.defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Added].self, from: $0) } ?? []
        for item in added {
            Task {
                do {
                    let url = URL(fileURLWithPath: item.path)
                    guard try await Self.signer(of: url) == item.team else {
                        throw Problem(errorDescription: "it's signed by someone else now. Remove it and add it again.")
                    }
                    try start(item, try await Self.read(url))
                } catch { problem = "\(item.name) didn't start: \(error.localizedDescription)" }
            }
        }
    }

    private static func read(_ appex: URL) async throws -> WKWebExtension {
        guard let bundle = Bundle(url: appex) else { throw Problem(errorDescription: "its app is gone.") }
        return try await WKWebExtension(appExtensionBundle: bundle)
    }

    /// The team that signed it; throws when the signature is broken or isn't Apple-issued.
    nonisolated private static func signer(of appex: URL) async throws -> String {
        try await Task.detached {
            var code: SecStaticCode?, requirement: SecRequirement?, info: CFDictionary?
            guard SecStaticCodeCreateWithPath(appex as CFURL, [], &code) == errSecSuccess, let code,
                  SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement) == errSecSuccess,
                  SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess,
                  SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
                  let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else {
                throw Problem(errorDescription: "its signature isn't valid, or its app is gone.")
            }
            return team
        }.value
    }

    private func start(_ item: Added, _ found: WKWebExtension) throws {
        let context = WKWebExtensionContext(for: found)
        context.uniqueIdentifier = item.id
        context.baseURL = URL(string: "webkit-extension://\(item.id)")!
        // What the user agreed to when they added it.
        for permission in found.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in found.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        try controller.load(context)
        contexts[item.id] = context
        context.loadBackgroundContent { _ in }
    }

    private func save() { BrowserData.defaults.set(try? JSONEncoder().encode(added), forKey: Self.key) }

    // MARK: Adding and removing

    func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        panel.message = "Choose an app that has a Safari extension, such as Bitwarden."
        guard panel.runModal() == .OK, let app = panel.url else { return }
        Task {
            do { try await add(app) } catch {
                let alert = NSAlert()
                alert.messageText = "“\(app.deletingPathExtension().lastPathComponent)” couldn't be added"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func add(_ app: URL) async throws {
        let plugIns = app.appendingPathComponent("Contents/PlugIns")
        let appex = (try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil))?.first {
            let kind = Bundle(url: $0)?.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
            return kind?["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension"
        }
        guard let appex else { throw Problem(errorDescription: "This app has no Safari extension.") }
        guard !added.contains(where: { $0.path == appex.path }) else { throw Problem(errorDescription: "It's already added.") }
        let team = try await Self.signer(of: appex)
        let found = try await Self.read(appex)
        let item = Added(id: UUID().uuidString.lowercased(), name: found.displayName ?? app.deletingPathExtension().lastPathComponent,
                         path: appex.path, team: team)
        guard agrees(to: found, item.name) else { return }
        try start(item, found)
        added.append(item)
        save()
        problem = nil
    }

    private func agrees(to found: WKWebExtension, _ name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Add “\(name)” \(found.displayVersion ?? "")?"
        let asks = found.requestedPermissions.map(\.rawValue).sorted().joined(separator: ", ")
        alert.informativeText = (found.allRequestedMatchPatterns.isEmpty ? ""
            : "It can read and change pages you open in Glance's Browser, passwords you type there included. ")
            + "Reload pages that are already open." + (asks.isEmpty ? "" : "\n\nIt asks for: \(asks).")
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func remove(_ item: Added) {
        let alert = NSAlert()
        alert.messageText = "Remove “\(item.name)”?"
        alert.informativeText = "What it saved in Glance goes too. Its app and your account stay."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let context = contexts.removeValue(forKey: item.id) {
            Task {
                let types = WKWebExtensionController.allExtensionDataTypes
                if let record = await controller.dataRecord(ofTypes: types, for: context) {
                    await controller.removeData(ofTypes: types, from: [record])
                }
                try? controller.unload(context)
            }
        }
        added.removeAll { $0.id == item.id }
        problem = nil
        save()
    }

    // MARK: Pages

    func opened(_ page: WebPage) {
        open.removeAll { $0.page == nil }
        open.append(Weak(page: page))
        controller.didOpenTab(page)
    }

    func closed(_ page: WebPage) {
        guard pages.contains(where: { $0 === page }) else { return }
        open.removeAll { $0.page === page }
        controller.didCloseTab(page, windowIsClosing: false)
    }

    /// It went to another address, or finished loading: password managers look for a login form then.
    func changed(_ page: WebPage) {
        guard pages.contains(where: { $0 === page }) else { return }
        controller.didChangeTabProperties([.URL, .loading, .title], for: page)
    }

    /// The user turned to this page.
    func activated(_ page: WebPage) {
        let previous = front
        front = page
        controller.didActivateTab(page, previousActiveTab: previous)
    }

    /// The extension's toolbar button, for this page.
    func press(_ item: Added, on page: WebPage?, near view: NSView?) {
        guard let context = contexts[item.id] else { return }
        anchor = view
        if let page { activated(page) }
        context.performAction(for: page)
    }
}

/// Every Browser page is a tab of one window: extensions only ask which page is in front.
@available(macOS 15.4, *)
extension WebPage: WKWebExtensionTab {
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func title(for context: WKWebExtensionContext) -> String? { webView.title }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !webView.isLoading }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { BrowserExtensions.shared }
    func isSelected(for context: WKWebExtensionContext) -> Bool {
        BrowserExtensions.shared.activeTab(for: context) === self
    }
}

@available(macOS 15.4, *)
extension BrowserExtensions: WKWebExtensionWindow, WKWebExtensionControllerDelegate {
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { pages }

    /// The page the keyboard is in, else the one a button was last pressed on, else the newest on screen.
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        let focused = pages.first { page in
            guard let window = page.webView.window, window.isKeyWindow, let view = window.firstResponder as? NSView else { return false }
            return view.isDescendant(of: page.webView)
        }
        return focused ?? front ?? pages.last { $0.webView.window != nil }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] { [self] }

    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { self }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let popover = action.popupPopover, let view = anchor ?? NSApp.keyWindow?.contentView else {
            return completionHandler(nil)
        }
        // Under the column's bar, at its right; a web view's top is y 0, a plain view's is its height.
        let top = view.isFlipped ? 0 : view.bounds.height - 1
        popover.show(relativeTo: NSRect(x: max(0, view.bounds.width - 56), y: top, width: 24, height: 1), of: view,
                     preferredEdge: view.isFlipped ? .maxY : .minY)
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for context: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        show(configuration.url, context)
        completionHandler(nil, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
                                for context: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        configuration.tabURLs.forEach { show($0, context) }
        completionHandler(nil, nil)
    }

    /// Bitwarden's Safari build asks its native half for these. An instant answer to "sleep" makes it ask again without
    /// end, at full CPU; its own app answers after 10 seconds.
    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any,
                                toApplicationWithIdentifier applicationIdentifier: String?, for context: WKWebExtensionContext,
                                replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        let message = message as? [String: Any]
        // It reads the clipboard back to clear only what it copied.
        if message?["command"] as? String == "readFromClipboard",
           context.webExtension.requestedPermissions.contains(where: { $0.rawValue == "clipboardRead" }) {
            return replyHandler(NSPasteboard.general.string(forType: .string) ?? "", nil)
        }
        if message?["command"] as? String == "copyToClipboard", let text = message?["data"] as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            // Clipboard managers skip what carries this.
            NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            return replyHandler(message, nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (message?["command"] as? String == "sleep" ? 10 : 0)) {
            replyHandler(nil, Problem(errorDescription: "Not available in Glance."))
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        show(context.optionsPageURL, context)
        completionHandler(nil)
    }

    /// The extension's own page in a small window, a web page in a Browser tab.
    private func show(_ url: URL?, _ context: WKWebExtensionContext) {
        guard let url else { return }
        if WebTools.isWeb(url) {
            _ = BrowserTabController.open(url: url, from: anchor?.window ?? NSApp.mainWindow)
        } else if url.absoluteString.hasPrefix(context.baseURL.absoluteString), let configuration = context.webViewConfiguration {
            let scheme = context.baseURL.scheme
            WebPopupWindow(configuration: configuration, title: context.webExtension.displayName ?? "Extension",
                           over: anchor?.window) { $0.scheme == scheme || $0.scheme == "about" }.webView.load(URLRequest(url: url))
        }
    }
}

/// The puzzle piece in the column's bar: each extension's button, then adding and removing.
@available(macOS 15.4, *)
struct ExtensionsMenu: View {
    @ObservedObject var model: BrowserColumnModel
    @ObservedObject private var extensions = BrowserExtensions.shared

    var body: some View {
        Menu {
            if let problem = extensions.problem { Text(problem) }
            ForEach(extensions.added) { item in
                Button(item.name) {
                    extensions.press(item, on: model.selected.page, near: model.webView ?? model.window?.contentView)
                }
            }
            if !extensions.added.isEmpty { Divider() }
            Button("Add from an App…") { extensions.pick() }
            if !extensions.added.isEmpty {
                Menu("Remove") { ForEach(extensions.added) { item in Button(item.name) { extensions.remove(item) } } }
            }
        } label: {
            Image(systemName: "puzzlepiece.extension").font(.system(size: 12.5)).foregroundStyle(StudioColors.muted)
                .frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Extensions")
        .accessibilityLabel("Extensions")
    }
}
