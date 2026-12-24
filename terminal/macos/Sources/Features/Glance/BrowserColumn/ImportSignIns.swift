import AppKit
import GlanceCore
import SwiftUI
import WebKit

/// The last import, for Settings and the New Tab offer.
struct SignInImport: Codable {
    let source: String
    let profile: String
    let date: Date
    let count: Int
    let sites: Int

    private static let key = "browserSignInImport"

    @MainActor static var last: SignInImport? {
        get { BrowserData.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SignInImport.self, from: $0) } }
        set { BrowserData.defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }
}

/// Import sign-ins (spec 2026-11-24-browser-column-design.md §3): a Chromium-family browser's cookies into the Browser's
/// store, when the user asks. Values are never logged, and go nowhere but that store.
@MainActor
final class SignInImporter: ObservableObject {
    enum Step: Equatable { case choose, importing, done, denied, failed(String) }

    @Published private(set) var step = Step.choose
    @Published private(set) var sources: [(source: ChromeSource, state: ChromeSource.Availability)] = []
    @Published var sourceID = "" { didSet { if sourceID != oldValue { profileID = profiles.first?.id ?? "" } } }
    @Published var profileID = ""
    @Published private(set) var found = ChromeCookies.Found()

    init() { look() }

    var selected: (source: ChromeSource, state: ChromeSource.Availability)? { sources.first { $0.source.id == sourceID } }
    var profiles: [ChromeSource.Profile] {
        if case .ready(let profiles)? = selected?.state { profiles } else { [] }
    }
    var isBlocked: Bool { selected?.state == .blocked }

    func look() {
        sources = ChromeSource.all.map { ($0, $0.availability()) }.filter { $0.1 != .missing }
        if selected == nil { sourceID = sources.first?.source.id ?? "" }
        if !profiles.contains(where: { $0.id == profileID }) { profileID = profiles.first?.id ?? "" }
    }

    /// macOS keeps other apps out of a browser's data; a folder the user picks in an open panel is theirs to give.
    func pickFolder() {
        guard let source = selected?.source else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.directoryURL = source.root()
        panel.prompt = "Allow"
        panel.message = "Choose \(source.name)'s folder, “\(source.root().lastPathComponent)”, to let Glance read its sign-ins."
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        guard picked.standardizedFileURL == source.root().standardizedFileURL else {
            step = .failed("That isn't \(source.name)'s folder. Choose \(source.root().path).")
            return
        }
        look()
        step = isBlocked ? .failed("macOS still doesn't let Glance read \(source.name)'s folder.") : .choose
    }

    func run() {
        look()
        guard let source = selected?.source, let profile = profiles.first(where: { $0.id == profileID }) else {
            step = .choose
            return
        }
        step = .importing
        // A plain queue: the Keychain call waits on macOS's prompt for as long as the user takes.
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.read(source, profile)
            Task { @MainActor in await self.finish(result, source: source, profile: profile) }
        }
    }

    private enum Outcome { case found(ChromeCookies.Found), denied, blocked, failed(String) }

    private nonisolated static func read(_ source: ChromeSource, _ profile: ChromeSource.Profile) -> Outcome {
        let password: String
        switch source.safeStoragePassword() {
        case .success(let value): password = value
        case .failure(.denied): return .denied
        case .failure(.missing): return .failed("\(source.name) has no key in your keychain. Open it once, then try again.")
        }
        do {
            return .found(try ChromeCookies.read(profile: source.root().appendingPathComponent(profile.id), password: password))
        } catch ChromeCookies.Failure.blocked {
            return .blocked
        } catch ChromeCookies.Failure.noCookies {
            return .failed("\(source.name)'s profile “\(profile.name)” has no cookies yet.")
        } catch ChromeCookies.Failure.unreadable(let reason) {
            return .failed("\(source.name)'s cookies couldn't be read. \(reason)")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func finish(_ outcome: Outcome, source: ChromeSource, profile: ChromeSource.Profile) async {
        switch outcome {
        case .denied: step = .denied
        case .blocked:
            step = .failed("macOS doesn't let Glance read \(source.name)'s cookies.")
        case .failed(let message): step = .failed(message)
        case .found(let found) where found.cookies.isEmpty:
            step = .failed(found.skipped > 0 ? "None of \(source.name)'s \(found.skipped) cookies could be read."
                : "\(source.name)'s profile “\(profile.name)” isn't signed in anywhere.")
        case .found(let found):
            let store = BrowserData.dataStore.httpCookieStore
            for cookie in found.cookies { await store.setCookie(cookie) }
            self.found = found
            SignInImport.last = SignInImport(source: source.name, profile: profile.name, date: Date(),
                                             count: found.cookies.count, sites: found.sites.count)
            step = .done
        }
    }
}

/// The sheet, from the signed-off replica (design-system/glance/prototype/browsercol.js), plus the step for macOS
/// keeping Glance out of the browser's folder.
struct ImportSignInsSheet: View {
    let close: () -> Void
    @StateObject private var model = SignInImporter()
    @State private var showsSites = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(20)
            .frame(width: 440, alignment: .leading)
            .background(StudioColors.card)
            .onExitCommand { if model.step != .importing { close() } }
    }

    private var name: String { model.selected?.source.name ?? "" }

    @ViewBuilder private var content: some View {
        switch model.step {
        case _ where model.sources.isEmpty:
            title("No browser to import from")
            line("Glance can bring sign-ins from Chrome, Arc, Brave, Edge, Comet or Chromium. None of them is set up on this Mac.")
            actions { StudioButton(title: "Close", action: close) }
        case .choose:
            title("Import sign-ins")
            line("Copies the sites you're signed in to, so they open signed in here and in the Browser. Nothing leaves this Mac.")
            picker("From", model.sources.map { SegmentItem(value: $0.source.id, title: $0.source.name, count: nil) },
                   $model.sourceID)
            if model.isBlocked { blocked } else { ready }
        case .importing:
            title("Importing sign-ins from \(name)…")
            ProgressView().progressViewStyle(.linear).tint(StudioColors.coral)
            line("macOS may ask to use “\(model.selected?.source.keyName ?? "") Safe Storage”: the key \(name) keeps its sign-ins under.")
        case .done: done
        case .denied:
            title("Glance couldn't read \(name)'s sign-ins")
            line("Glance needs \(name)'s key to read its sign-ins. Try again and choose Allow.")
            retry
        case .failed(let message):
            title("Glance couldn't import from \(name)")
            line(message)
            if model.isBlocked { blocked } else { retry }
        }
    }

    @ViewBuilder private var ready: some View {
        if model.profiles.count > 1 {
            HStack(spacing: 12) {
                label("Profile")
                SettingsMenu(label: "Profile", title: model.profiles.first { $0.id == model.profileID }?.name ?? "",
                             options: model.profiles.map { SegmentItem(value: $0.id, title: $0.name, count: nil) },
                             selection: model.profileID) { model.profileID = $0 }
            }
        }
        fine("Sites that keep you signed in some other way (local storage) ask once here, then stay signed in. Some "
            + "sites, like Google and banks, tie a sign-in to the device and ask you to sign in again anyway.")
        actions {
            StudioButton(title: "Cancel", action: close)
            StudioButton(title: "Import", style: .primary) { model.run() }
        }
    }

    @ViewBuilder private var blocked: some View {
        line("macOS keeps apps out of \(name)'s data until you allow it. Choose its folder to let Glance read it.")
        fine("If that isn't enough, turn on Glance Studio in System Settings → Privacy & Security → Full Disk Access. "
            + "Programs you run in Studio's terminals get that access too, so turn it off again after the import.")
        actions {
            StudioButton(title: "Cancel", action: close)
            StudioButton(title: "System Settings…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
            StudioButton(title: "Choose Folder…", style: .primary) { model.pickFolder() }
        }
    }

    @ViewBuilder private var done: some View {
        let sites = model.found.sites
        title("Imported \(model.found.cookies.count.formatted()) sign-ins for \(sites.count.formatted()) sites")
        line((model.found.skipped > 0 ? "\(model.found.skipped.formatted()) skipped. " : "")
            + "Open a site in the column and you're signed in. Reload pages that were already open.")
        Button { showsSites.toggle() } label: {
            HStack(spacing: 4) {
                StudioIcon(showsSites ? .chevronDown : .chevronRight, size: 12)
                Text("Sites").font(.studio(12.5, .medium))
            }
            .foregroundStyle(StudioColors.body).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showsSites ? "Expanded" : "Collapsed")
        if showsSites {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(sites, id: \.host) { row($0.host, "\($0.count)") }
                    ForEach(model.found.unreadable.sorted { $0.key < $1.key }, id: \.key) { row($0.key, "Couldn't be read") }
                    if model.found.partitioned > 0 { row("Set inside other sites' pages", "\(model.found.partitioned) skipped") }
                }
                .padding(4)
            }
            .frame(maxHeight: 220)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(StudioColors.line2, lineWidth: 1))
        }
        actions { StudioButton(title: "Done", style: .primary, action: close) }
    }

    private var retry: some View {
        actions {
            StudioButton(title: "Cancel", action: close)
            StudioButton(title: "Try Again", style: .primary) { model.run() }
        }
    }

    // MARK: Pieces

    private func title(_ text: String) -> some View {
        Text(text).font(.studio(15, .semibold)).foregroundStyle(StudioColors.ink).accessibilityAddTraits(.isHeader)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.studio(13)).foregroundStyle(StudioColors.body).fixedSize(horizontal: false, vertical: true)
    }

    private func fine(_ text: String) -> some View {
        Text(text).font(.studio(11.5)).foregroundStyle(StudioColors.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.studio(12.5, .medium)).foregroundStyle(StudioColors.muted).frame(width: 48, alignment: .leading)
    }

    private func picker(_ name: String, _ options: [SegmentItem<String>], _ selection: Binding<String>) -> some View {
        HStack(spacing: 12) {
            label(name)
            SettingsMenu(label: name, title: options.first { $0.value == selection.wrappedValue }?.title ?? "",
                         options: options, selection: selection.wrappedValue) { selection.wrappedValue = $0 }
        }
    }

    private func row(_ host: String, _ detail: String) -> some View {
        HStack(spacing: 8) {
            Text(host).font(.studio(12.5)).foregroundStyle(StudioColors.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(detail).font(.studioMono(11.5)).foregroundStyle(StudioColors.muted)
        }
        .padding(.horizontal, 6).frame(height: 26)
    }

    private func actions<Content: View>(@ViewBuilder _ buttons: () -> Content) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            buttons()
        }
        .padding(.top, 6)
    }
}
