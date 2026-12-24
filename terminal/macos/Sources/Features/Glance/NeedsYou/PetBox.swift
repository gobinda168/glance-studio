import AppKit
import Carbon
import GlanceCore
import GlanceKit
import SwiftUI

/// The pet's small panel beside it: who it is, the user's secrets, or Catch me up in short.
@MainActor
final class PetBox: NSObject {
    enum Page { case about, secrets, brief }
    static let width: CGFloat = 320
    static let margin: CGFloat = 20

    var onResize: ((Double) -> Void)?
    var onRename: (() -> Void)?
    private var window: GlanceKeyPanel?
    private var height: CGFloat = 200
    /// Touch ID is up: it takes the keyboard, which isn't the user leaving.
    private var asking = false
    /// The size slider is being dragged: the box holds still, or it would run from under the pointer as the pet grows.
    private var holding = false
    private(set) var isOpen = false

    func show(_ page: Page) {
        close()
        let window = self.window ?? make()
        self.window = window
        isOpen = true
        NoticeCards.shared.refresh()
        asking = false
        let host = FirstMouseHostingView(rootView: PetBoxView(page: page, name: Prefs.petName, size: Prefs.petSize, actions: .init(
            close: { [weak self] in self?.close() },
            rename: { [weak self] in
                Prefs.petName = $0
                self?.onRename?()
                OrbAssistant.shared.characterChanged()
            },
            resize: { [weak self] in self?.onResize?($0) },
            sizing: { [weak self] in
                self?.holding = $0
                self?.place()
            },
            asking: { [weak self] in
                self?.asking = $0
                // Touch ID may hand the keyboard to another app: Esc has to keep working here.
                if !$0, self?.isOpen == true { self?.window?.makeKey() }
            },
            edit: { [weak self] target, model in self?.edit(target, model) },
            measured: { [weak self] in
                self?.height = $0
                self?.place()
            })))
        host.sizingOptions = []
        window.contentView = host
        place()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        holding = false
        window?.orderOut(nil)
        window?.contentView = nil
        NoticeCards.shared.refresh()
    }

    func place() {
        guard isOpen, !holding, let window, let card = PetOrb.shared.beside(CGSize(width: Self.width, height: height)) else { return }
        window.setFrame(card.insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
    }

    private func make() -> GlanceKeyPanel {
        let window = GlanceKeyPanel(title: "Glance")
        window.onKey = { [weak self] event in
            switch (event.modifierFlags.intersection([.command, .option, .control, .shift]), Int(event.keyCode)) {
            case ([], kVK_Escape), (.command, kVK_ANSI_W):
                self?.close()
                return true
            default: return false
            }
        }
        // The user went on to something else.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.asking { self.close() } }
        }
        return window
    }

    /// The list comes back once the editor is done, with what changed.
    private func edit(_ target: SecretEditTarget, _ model: SecretsModel) {
        close()
        SecretEditorWindow.show(target, model: model) { [weak self] in
            if PetOrb.shared.isShown { self?.show(.secrets) }
        }
    }
}

private struct PetBoxView: View {
    struct Actions {
        let close: () -> Void
        let rename: (String) -> Void
        let resize: (Double) -> Void
        let sizing: (Bool) -> Void
        let asking: (Bool) -> Void
        let edit: (SecretEditTarget, SecretsModel) -> Void
        let measured: (CGFloat) -> Void
    }

    let page: PetBox.Page
    @State var name: String
    @State var size: Double
    let actions: Actions
    @FocusState private var nameFocused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(.studio(13, .semibold)).foregroundStyle(StudioColors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                BoardCardAction(icon: .close, title: "Close (Esc)", revealed: true, action: actions.close)
            }
            .padding(.leading, 16).padding(.trailing, 8)
            .frame(height: 44)
            Group {
                switch page {
                case .about:
                    nameAndSize
                    PetAbout()
                case .secrets: PetSecrets(asking: actions.asking, edit: actions.edit)
                case .brief: PetBrief(close: actions.close)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .frame(width: PetBox.width)
        .background(reduceTransparency ? AnyShapeStyle(StudioColors.solid) : AnyShapeStyle(.thickMaterial))
        .clipShape(Self.shape)
        .overlay(Self.shape.strokeBorder(StudioColors.line3, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actions.measured($0) }
        .padding(PetBox.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var title: String {
        switch page {
        case .about: "About \(PetName.clean(name))"
        case .secrets: "Secrets"
        case .brief: "Catch me up"
        }
    }

    private var nameAndSize: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                Text("Name").font(.studio(12.5)).foregroundStyle(StudioColors.muted)
                TextField("", text: $name)
                    .textFieldStyle(.plain)
                    .font(.studio(13, .medium)).foregroundStyle(StudioColors.ink)
                    .focused($nameFocused)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioColors.field))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(nameFocused ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
                    .accessibilityLabel("Name")
                    .onChange(of: name) {
                        if name.count > PetName.limit { name = String(name.prefix(PetName.limit)) }
                        actions.rename(name)
                    }
                    .onAppear { DispatchQueue.main.async { nameFocused = true } }
            }
            GridRow {
                Text("Size").font(.studio(12.5)).foregroundStyle(StudioColors.muted)
                HStack(spacing: 8) {
                    Slider(value: $size, in: PetPlace.sizes) { actions.sizing($0) }
                        .tint(StudioColors.coral)
                        .accessibilityLabel("Size")
                        .onChange(of: size) { actions.resize(size) }
                    Text("\(Int(size))").font(.studioMono(11.5)).foregroundStyle(StudioColors.body)
                        .frame(width: 28, alignment: .trailing)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// Its voice, its character and what it knows about the user. The next question to it starts a new conversation.
private struct PetAbout: View {
    @State private var voice = Prefs.petVoice
    @State private var pitch = Prefs.petPitch
    @State private var sounds = Prefs.petSounds
    @State private var nature = Prefs.petNature
    @State private var about = Prefs.petAbout
    @State private var memory = Prefs.petMemory
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    label("Voice")
                    SettingsMenu(label: "Voice", title: voice.name,
                                 options: KokoroVoices.all.map { SegmentItem(value: $0.id, title: "\($0.name) · \($0.detail)", count: nil) },
                                 selection: voice.id, width: 150) {
                        voice = KokoroVoices.option(id: $0)
                        Prefs.petVoice = voice
                        hello()
                    }
                }
                GridRow {
                    label("Pitch")
                    Slider(value: $pitch, in: Prefs.petPitches) {
                        guard !$0 else { return }
                        Prefs.petPitch = pitch
                        hello()
                    }
                    .tint(StudioColors.coral)
                    .accessibilityLabel("Pitch")
                }
                GridRow {
                    label("Sounds")
                    SettingsSwitch(label: "Sounds", isOn: Binding(get: { sounds }, set: {
                        sounds = $0
                        Prefs.petSounds = $0
                        if $0 { PetSound.smile.play() } else { PetSound.stop() }
                    }))
                }
            }
            heading("Character")
            SegmentedTabs(items: PetCharacter.Nature.allCases.map { SegmentItem(value: $0, title: $0.name, count: nil) }, selection: $nature, fill: true)
                .onChange(of: nature) {
                    Prefs.petNature = nature
                    OrbAssistant.shared.characterChanged()
                }
            TextField("Anything else, like “loves space facts”", text: $about)
                .textFieldStyle(.plain)
                .font(.studio(13)).foregroundStyle(StudioColors.ink)
                .focused($focused)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioColors.field))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(focused ? StudioColors.coral : StudioColors.line3, lineWidth: 1))
                .accessibilityLabel("Anything else about its character")
                .onChange(of: about) {
                    if about.count > PetCharacter.aboutLimit { about = String(about.prefix(PetCharacter.aboutLimit)) }
                    Prefs.petAbout = about
                    OrbAssistant.shared.characterChanged()
                }
            heading("What it remembers")
            if memory.isEmpty {
                Text("Nothing yet.").font(.studio(12.5)).foregroundStyle(StudioColors.muted)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(memory, id: \.self) { fact in
                            HStack(spacing: 8) {
                                Text(fact).font(.studio(12.5)).foregroundStyle(StudioColors.body)
                                    .lineLimit(1).help(fact)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                BoardCardAction(icon: .close, title: "Forget: \(fact)", revealed: true) { forget(fact) }
                            }
                            .frame(height: 30)
                        }
                    }
                }
                .frame(height: min(CGFloat(memory.count) * 30, 135))
            }
        }
        .padding(.top, 12)
    }

    private func label(_ text: String) -> some View { Text(text).font(.studio(12.5)).foregroundStyle(StudioColors.muted) }
    private func heading(_ text: String) -> some View {
        Text(text).font(.studio(12, .semibold)).foregroundStyle(StudioColors.ink).accessibilityAddTraits(.isHeader)
    }

    /// How it sounds now.
    private func hello() { PetOrb.shared.talk.play([.say("Hi! I'm \(Prefs.petName).", .done)], captioned: false) }

    private func forget(_ fact: String) {
        // It may have learned something since this opened.
        Prefs.petMemory = Prefs.petMemory.filter { $0 != fact }
        memory = Prefs.petMemory
        OrbAssistant.shared.characterChanged()
    }
}

/// What needs the user, and the way to the page that sorts the rest.
private struct PetBrief: View {
    let close: () -> Void
    @ObservedObject private var catchUp = CatchMeUp.shared
    @ObservedObject private var board = BoardModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CatchMeUpBrief(model: board, more: {
                close()
                catchUp.open(from: nil)
                catchUp.showsAll = true
            }, open: { item in
                close()
                catchUp.show(item, from: nil)
            })
            switch catchUp.state {
            case .idle: EmptyView()
            case .running: if board.tasksReady { CatchMeUpWait() }
            case .failed(let why): CatchMeUpFailure(why: why)
            case .ready:
                let count = catchUp.groups.reduce(0) { $0 + $1.picks.count }
                if count > 0 {
                    StudioButton(title: "Tidy up \(count) \(count == 1 ? "session" : "sessions")…") {
                        close()
                        catchUp.open(from: nil)
                    }
                }
            }
        }
        .onAppear { catchUp.begin() }
    }
}

/// Settings → Secrets' list, short: names only. A value is typed, changed and revealed in the editor, never here.
private struct PetSecrets: View {
    let asking: (Bool) -> Void
    let edit: (SecretEditTarget, SecretsModel) -> Void
    @StateObject private var model = SecretsModel()
    @State private var unlocking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.locked {
                Text(model.problem ?? "Your secrets are locked.")
                    .font(.studio(12.5)).foregroundStyle(model.problem == nil ? StudioColors.body : StudioColors.danger)
                    .fixedSize(horizontal: false, vertical: true)
                SecretsButton(title: model.problem == nil ? "Unlock with Touch ID" : "Try Again", symbol: "touchid", style: .primary, busy: unlocking) { unlock() }
            } else {
                Text(model.rows.isEmpty ? "No secrets yet." : "Claude can use these, but never sees them.")
                    .font(.studio(12.5)).foregroundStyle(StudioColors.muted)
                if !model.rows.isEmpty { list }
                StudioButton(title: "Add a secret", icon: .plus, style: .primary) { edit(.new, model) }
            }
        }
        .onAppear { model.reload() }
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(model.rows) { row in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).font(.studioMono(12, .medium)).foregroundStyle(StudioColors.ink)
                            Text(row.note.isEmpty ? row.hosts.first ?? "" : row.note).font(.studio(11.5)).foregroundStyle(StudioColors.muted)
                        }
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        StudioButton(title: "Edit", height: 26) { open(row.id) }
                            .accessibilityLabel("Edit \(row.name)")
                    }
                    .frame(minHeight: 46)
                    .overlay(alignment: .top) { Rectangle().fill(StudioColors.line2).frame(height: 1) }
                }
            }
        }
        .frame(height: min(CGFloat(model.rows.count) * 46, 276))
    }

    private func unlock() {
        guard !unlocking else { return }
        unlocking = true
        asking(true)
        Task { @MainActor in
            await model.unlock()
            unlocking = false
            asking(false)
        }
    }

    /// The draft holds no value.
    private func open(_ id: UUID) {
        Task { @MainActor in
            if let draft = await model.draft(for: id) { edit(.existing(id, draft), model) } else { model.reload() }
        }
    }
}
