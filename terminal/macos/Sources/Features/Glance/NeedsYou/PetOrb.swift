import AppKit
import Combine
import GlanceCore
import GlanceKit
import SwiftUI

/// The pet (spec 2026-12-23-tasks-board-design.md §4): the one floating orb, over every app, Space and display, with a face,
/// a name and a size the user picks. While it shows, the other floating orbs stay away. It never takes the keyboard; its
/// boxes do, when a field in one is used. It can be talked to and played with (spec 2026-12-23-pet-play-design.md).
@MainActor
final class PetOrb: NSObject {
    static let shared = PetOrb()
    /// After this long with nothing new it holds still (idle: asleep), so it costs nothing.
    private static let restAfter: TimeInterval = 45

    private let model = PetModel()
    private var panel: NSPanel?
    private var handle: PetHandle?
    /// It moves only while its window can be seen.
    private var sight: AnyCancellable?
    private(set) var isShown = false
    /// Glance's own status (thinking, reading, speaking); what needs the user shows over it.
    var panelMode = "idle" { didSet { applyMode() } }
    /// The face for the orbs' mode, under a nap.
    private var mood = PetMood.idle
    private var awake = false
    /// What comes next when nothing new does: it falls asleep, or wakes for a moment.
    private var rest: DispatchWorkItem?
    /// The dragon's own movements, while it is awake.
    private var life: Task<Void, Never>?
    /// It woke by itself, so it yawns first.
    private var wokeItself = false
    private var queue: AnyCancellable?
    let box = PetBox()
    private(set) lazy var talk = PetTalk(outside)
    private var outside: PetTalk.Outside {
        var outside = PetTalk.Outside(
            listen: { GlanceTerminalHost.shared.dictation.press(for: AssistantVoice(pet: $0)) },
            release: { GlanceTerminalHost.shared.dictation.release() },
            cancel: { GlanceTerminalHost.shared.dictation.cancel() },
            loudness: { GlanceTerminalHost.shared.dictation.loudness },
            trick: { [weak self] in await self?.perform($0) ?? false },
            halt: { [weak self] in self?.halt() })
        outside.guess = { GlanceTerminalHost.shared.dictation.guess($0) }
        outside.guessed = { GlanceTerminalHost.shared.dictation.guessed }
        return outside
    }
    private(set) lazy var caption = PetCaption(talk)
    private var talking: Set<AnyCancellable> = []
    /// Its square, where it is or on its way to.
    private var spot = NSRect.zero
    /// Changes with every trick, so that one knows when another came in between.
    private var run = 0
    private var hand = PetHand()
    private var flight: (path: PetFlight, at: TimeInterval, clock: Timer)?
    private var strokes = (count: 0, last: Date.distantPast)
    private var tickled = Date.distantPast
    private var spun = Date.distantPast
    private var smiled = Date.distantPast
    private var remarked = Date.distantPast
    /// With the upgraded core: a thought of its own now and then.
    private var musing: Timer?
    /// What it looks like, ball and dragon alike: a window of its own under the pet's, that the mouse goes through. The dragon reaches far
    /// past the pet, so it is bigger while there is one.
    private var stage: (window: NSPanel, view: PetStage)?
    /// The pointer, wherever it is: the dragon looks at it.
    private var watching: [Any] = []
    /// On its way to where it was called.
    private var trip: (path: PetTrip, from: TimeInterval, clock: Timer)?
    private let calls = PetCallMonitor()
    /// Until then clicks are the ones that called it, going on.
    private var deafUntil = 0.0

    override private init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(forName: OrbAttention.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PetOrb.shared.applyMode() }
        }
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                PetOrb.shared.land()
                PetOrb.shared.stopTrip()
                PetOrb.shared.settle()
            }
        }
        // The nudges' "is an orb on screen", and fn held over it talks to the assistant.
        OrbAttention.register(self) { [weak self] in self?.square }
        box.onResize = { [weak self] in self?.resize(to: $0, done: true) }
        box.onRename = { [weak self] in self?.label() }
        calls.onCall = { [weak self] in self?.summon(to: $0) }
        calls.isDeaf = { [weak self] in self?.ignoresPress() ?? true }
    }

    /// Its square on screen, while it shows.
    var square: NSRect? { isShown && panel != nil ? spot : nil }

    /// Where a panel of this size goes beside it.
    func beside(_ size: CGSize) -> NSRect? {
        guard let square, let area = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: square.midX, y: square.midY)) })?.visibleFrame
        else { return nil }
        return PetPlace.beside(square, size: size, in: area, reach: model.geared ? square.width * 0.8 : 0)
    }

    // MARK: Showing

    /// Follows the features and the setting. Turned off, it goes completely: its windows, its shapes and everything that watched for it.
    func sync() {
        let wanted = StudioFeatures.shared.petOn && Prefs.petShown
        PetCore.shared.isAllowed = wanted && StudioFeatures.shared.isOn(.petCore)
        muse(PetCore.shared.isAllowed)
        guard wanted != isShown else { return }
        if wanted {
            let renderer: Pet3DRenderer
            do { renderer = try PetStage.renderer() } catch {
                return NSLog("Glance Studio: the pet can't be drawn, so the ordinary orb stays: \(error)")
            }
            isShown = true
            PetVoice.hold(true)
            let panel = make(), window = Self.clear(), view = PetStage(model: model, renderer: renderer)
            window.ignoresMouseEvents = true
            window.contentView = NSView()
            window.contentView.map { $0.addSubview(view); view.fill($0) }
            self.panel = panel
            stage = (window, view)
            settle()
            panel.orderFrontRegardless()
            window.order(.below, relativeTo: panel.windowNumber)
            BoardModel.shared.startQueue()
            queue = BoardModel.shared.$calls.map(\.count).removeDuplicates().sink { [weak self] count in
                self?.model.count = count
                self?.label()
            }
            OrbChannelHub.shared.petTalk = talk
            talk.$state.combineLatest(talk.$face, talk.$isChatting).sink { [weak self] in self?.talked($0, $1, $2) }.store(in: &talking)
            talk.$caption.removeDuplicates().sink { [weak self] in
                self?.caption.show($0)
                DispatchQueue.main.async { NoticeCards.shared.refresh() }
            }.store(in: &talking)
            applyMode()
            wake()
            calls.start()
        } else {
            isShown = false
            PetVoice.hold(false)
            calls.stop()
            stopTrip()
            queue = nil
            BoardModel.shared.stopQueue()
            rest?.cancel()
            halt()
            land()
            model.geared = false
            model.held = false
            model.stance = nil
            model.feeling = nil
            model.hovering = false
            model.look = .zero
            watch(false)
            live(false)
            talk.end()
            talking = []
            OrbChannelHub.shared.petTalk = nil
            caption.show(nil)
            model.talk = nil
            model.moving = false
            box.close()
            sight = nil
            panel?.orderOut(nil)
            panel?.contentView = nil
            stage?.window.orderOut(nil)
            stage?.window.contentView = nil
            (panel, handle, stage) = (nil, nil, nil)
        }
        GlanceLayoutModel.shared.petShown = wanted
        GlanceTerminalHost.shared.overlay?.showsOrb = !wanted
        NeedsYouStudio.shared.orbsChanged()
        // The card is beside it, or back at the top of the screen.
        NoticeCards.shared.place()
    }

    /// Over every app, Space and display, and nothing to see of its own.
    private static func clear() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.canHide = false // ⌘H on Studio leaves it: it belongs to every app
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        return panel
    }

    private func make() -> NSPanel {
        let panel = Self.clear()
        panel.allowsToolTipsWhenApplicationIsInactive = true
        let container = NSView()
        let host = NSHostingView(rootView: PetView(model: model))
        host.sizingOptions = []
        let handle = PetHandle(orb: self, model: model)
        for view in [host, handle] { container.addSubview(view) }
        host.fill(container)
        panel.contentView = container
        self.handle = handle
        sight = NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: panel).sink { [weak self] _ in self?.updateMoving() }
        return panel
    }

    // MARK: Place and size

    private static var displays: [PetDisplay] {
        NSScreen.screens.map { screen in
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            // The UUID, not the number: a display can come back with another number.
            let id = CGDisplayCreateUUIDFromDisplayID(number).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
            return PetDisplay(id: id ?? "\(number)", area: screen.visibleFrame)
        }
    }

    /// Where it belongs, whole on its display.
    private func settle(animated: Bool = false) {
        model.size = Prefs.petSize
        guard let square = PetPlace.frame(Prefs.petPlace, size: model.size, on: Self.displays) else { return }
        put(square, animated: animated)
    }

    private func put(_ square: NSRect, animated: Bool = false) {
        guard let panel else { return }
        spot = square
        let room = PetPart.room(square.width), side = square.width + 2 * PetPart.margin
        let frame = square.insetBy(dx: -PetPart.margin - room, dy: -PetPart.margin - room)
        // The mouse is for the pet, not for the room its tricks need.
        handle?.frame = NSRect(x: room, y: room, width: side, height: side)
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                panel.animator().setFrame(frame, display: true)
                stage?.window.animator().setFrame(stageFrame(square), display: true)
            }, completionHandler: { MainActor.assumeIsolated { PetOrb.shared.moved() } })
        } else {
            panel.setFrame(frame, display: true)
            stage?.window.setFrame(stageFrame(square), display: true)
            moved()
        }
    }

    private func moved() {
        NeedsYouPanel.shared.petMoved()
        NoticeCards.shared.place()
        QuickReplyPanel.shared.petMoved()
        box.place()
        caption.place()
    }

    private func put(center: NSPoint) {
        put(NSRect(x: center.x - model.size / 2, y: center.y - model.size / 2, width: model.size, height: model.size))
    }

    /// The mouse went down on it. True when that caught it in the air.
    fileprivate func grabbed() -> Bool {
        hand = PetHand()
        let caught = flight != nil || trip != nil
        if caught { PetSound.stop() }
        land()
        stopTrip()
        return caught
    }

    fileprivate func drag(center: NSPoint, at time: TimeInterval) {
        guard isShown else { return }
        hand.move(to: center, at: time)
        model.held = true
        model.feeling = .surprised
        if model.act != nil || model.change != nil || model.habit != nil { halt() }
        if !Self.isStill {
            let speed = hand.speed(at: time).dx, ear = max(-20, min(20, speed / 50))
            model.stance = PetStance(tilt: max(-22, min(22, speed / 60)), scale: CGSize(width: 1, height: 1.05), ears: CGSize(width: ear, height: ear))
        }
        put(center: center)
    }

    /// Let go: it stays there, or flies when it was moving.
    fileprivate func drop(at time: TimeInterval) {
        model.held = false
        model.stance = nil
        model.feeling = nil
        guard let square else { return }
        let speed = hand.speed(at: time), shaken = hand.shaken(at: time)
        let place = PetPlace.of(center: NSPoint(x: square.midX, y: square.midY), on: Self.displays)
        if !shaken, !Self.isStill, hypot(speed.dx, speed.dy) > PetFlight.least, let area = Self.displays.first(where: { $0.id == place?.display })?.area {
            return fly(speed, in: area)
        }
        Prefs.petPlace = place
        settle(animated: true)
        if shaken { woozy() }
    }

    // MARK: Playing

    private static var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// It may say something nobody asked for.
    private var isFree: Bool { !talk.isBusy && !NoticeCards.shared.isVisible && !Prefs.petMuted }

    /// Does it, over whatever its face says. False when something else came in between.
    @discardableResult
    func perform(_ trick: PetTrick) async -> Bool {
        guard isShown else { return false }
        endChange()
        run += 1
        let mine = run
        PetSound.trick(trick).play()
        model.habit = nil
        model.act = PetAct(trick: trick, from: Date())
        wake()
        // With Reduce Motion it's a face for a moment.
        try? await Task.sleep(for: .seconds(Self.isStill ? 1.2 : trick.seconds))
        guard run == mine else { return false }
        model.act = nil
        return true
    }

    private func halt() {
        run += 1
        PetSound.stop()
        model.act = nil
        model.habit = nil
        endChange()
    }

    // MARK: The dragon (spec 2026-12-24-pet-gear-design.md)

    /// Turns into the dragon, or back; halfway there, from where it is. A drag, a throw or a trick ends the show at once, on the side it was
    /// going to.
    private func gear(_ up: Bool) async {
        guard isShown, let stage, model.geared != up else { return }
        let was = model.change, date = Date()
        if up, was == nil {
            do { try stage.view.setDragon(true) } catch { return NSLog("Glance Studio: the dragon can't be drawn, so the pet stays a ball: \(error)") }
        }
        let change = PetChange(up: up, from: date, start: PetGear.start(from: model.gear(at: date).p, up: up))
        run += 1
        model.act = nil
        model.habit = nil
        model.geared = up
        model.change = Self.isStill ? nil : change
        stage.window.setFrame(stageFrame(spot), display: true)
        moved()
        wake()
        (up ? PetSound.gearUp : .gearDown).play(from: change.start * PetGear.seconds(up: up))
        if model.change != nil {
            if was == nil { light(true) }
            try? await Task.sleep(for: .seconds(change.seconds))
            guard model.change == change else { return }
        }
        endChange()
    }

    private func endChange() {
        light(false)
        if model.change != nil { model.change = nil }
        guard !model.geared, let stage else { return }
        try? stage.view.setDragon(false) // nothing to read, nothing to go wrong
        stage.window.setFrame(stageFrame(spot), display: true)
        watch(false)
        live(false)
    }

    /// The light behind it and the flame before it, only for as long as it changes.
    private func light(_ on: Bool) {
        guard let stage, let all = stage.window.contentView else { return }
        for view in all.subviews where view !== stage.view { view.removeFromSuperview() }
        guard on else { return }
        for isFront in [false, true] {
            let host = NSHostingView(rootView: PetEffects(model: model, isFront: isFront))
            host.sizingOptions = []
            all.addSubview(host, positioned: isFront ? .above : .below, relativeTo: stage.view)
            host.fill(all)
        }
    }

    // MARK: Called by the clicks

    /// It comes in one arc, then turns into the dragon, or back.
    private func summon(to point: NSPoint) {
        guard isShown, !model.held, let square, let area = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame else { return }
        deafUntil = CACurrentMediaTime() + 0.7
        box.close()
        NeedsYouPanel.shared.close()
        land()
        stopTrip()
        halt()
        wake()
        let path = PetTrip(from: CGPoint(x: square.midX, y: square.midY), to: point, size: model.size, in: area)
        guard !Self.isStill else { return arrive(path) }
        PetSound.call.play()
        let clock = Timer(timeInterval: 1 / 60, repeats: true) { _ in MainActor.assumeIsolated { PetOrb.shared.travel() } }
        trip = (path, CACurrentMediaTime(), clock)
        RunLoop.main.add(clock, forMode: .common)
    }

    private func travel() {
        guard let trip else { return }
        let p = (CACurrentMediaTime() - trip.from) / trip.path.seconds
        guard p < 1 else { return arrive(trip.path) }
        model.stance = trip.path.stance(at: p)
        model.feeling = .surprised
        put(center: trip.path.center(at: p))
    }

    private func arrive(_ path: PetTrip) {
        put(center: path.center(at: 1))
        stopTrip(at: path.center(at: 1))
        let up = !model.geared
        Task {
            await gear(up)
            remark(on: .called)
        }
    }

    /// Caught on its way, it stays there.
    private func stopTrip() {
        guard trip != nil else { return }
        stopTrip(at: CGPoint(x: spot.midX, y: spot.midY))
    }

    private func stopTrip(at center: CGPoint) {
        trip?.clock.invalidate()
        trip = nil
        model.stance = nil
        model.feeling = nil
        Prefs.petPlace = PetPlace.of(center: center, on: Self.displays)
    }

    /// Someone who calls it often clicks on as it lands.
    fileprivate func ignoresPress() -> Bool {
        let now = CACurrentMediaTime()
        guard now < deafUntil else { return false }
        deafUntil = now + 0.5
        return true
    }

    func owns(_ window: NSWindow) -> Bool { window === panel || window === stage?.window }

    /// Room for a backflip; the dragon's wings and flame need 440 of the pet's 120 units.
    private func stageFrame(_ square: NSRect) -> NSRect {
        let isBig = model.geared || model.change != nil, reach = isBig ? square.width * (440 / 120 - 1) / 2 : PetPart.margin + PetPart.room(square.width)
        return square.insetBy(dx: -reach, dy: -reach)
    }

    /// Follows the pointer while the dragon is awake.
    private func watch(_ on: Bool) {
        guard on == watching.isEmpty else { return }
        watching.forEach(NSEvent.removeMonitor)
        watching = on ? [
            NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in MainActor.assumeIsolated { PetOrb.shared.glance() } },
            NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
                MainActor.assumeIsolated { PetOrb.shared.glance() }
                return event
            },
        ].compactMap { $0 } : []
    }

    /// It looks at the pointer, and turns round to it when that is well to its other side.
    private func glance() {
        let at = NSEvent.mouseLocation, by = CGVector(dx: at.x - spot.midX, dy: spot.midY - at.y), far = max(hypot(by.dx, by.dy), 1)
        model.gaze = CGVector(dx: by.dx / far, dy: by.dy / far)
        let facing = by.dx < 0 ? 1.0 : -1
        if abs(by.dx) > spot.width * 0.8, model.facing != facing { model.facing = facing }
    }

    private func fly(_ speed: CGVector, in area: NSRect) {
        guard let square else { return }
        halt()
        wake()
        let clock = Timer(timeInterval: 1 / 60, repeats: true) { _ in MainActor.assumeIsolated { PetOrb.shared.flew() } }
        flight = (PetFlight(center: CGPoint(x: square.midX, y: square.midY), speed: speed, size: model.size, in: area), CACurrentMediaTime(), clock)
        RunLoop.main.add(clock, forMode: .common)
    }

    private func flew() {
        guard var path = flight?.path, let last = flight?.at else { return }
        let now = CACurrentMediaTime(), bounces = path.bounces
        path.step(now - last)
        if path.bounces > bounces { PetSound.bounce.play() }
        flight?.path = path
        flight?.at = now
        model.stance = path.stance
        model.feeling = path.face
        put(center: path.center)
        guard path.landed else { return }
        land()
        guard !talk.isBusy else { return }
        if path.bounces >= 4 { woozy() } else { Task { if await perform(.laugh) { remark(on: .thrown) } } }
    }

    /// The flight is over, wherever it is: that is its place now.
    private func land() {
        guard let flight else { return }
        flight.clock.invalidate()
        self.flight = nil
        model.stance = nil
        model.feeling = nil
        Prefs.petPlace = PetPlace.of(center: flight.path.center, on: Self.displays)
    }

    /// Shaken, or bounced about. Twice in a quarter of a minute is too much.
    private func woozy() {
        let again = Date().timeIntervalSince(spun) < 15
        spun = Date()
        Task {
            guard !again else { return _ = await perform(.sulk) }
            guard await perform(.dizzy) else { return }
            let line = await PetCore.shared.remark(on: .dizzy) ?? "Whoa. Everything is spinning."
            if isFree { talk.play([.say(line, .dizzy)]) }
        }
    }

    /// Only the upgraded core has something to say here; at most once in 20 seconds.
    private func remark(on event: PetEvent) {
        guard PetCore.shared.isOn, isFree, Date().timeIntervalSince(remarked) > 20 else { return }
        remarked = Date()
        Task {
            guard let line = await PetCore.shared.remark(on: event), isFree, model.act == nil else { return }
            talk.play([.say(line, event.face)])
        }
    }

    /// Every 20 minutes, shown and never said: nobody asked.
    private func muse(_ on: Bool) {
        guard on != (musing != nil) else { return }
        musing?.invalidate()
        musing = !on ? nil : Timer.scheduledTimer(withTimeInterval: 20 * 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                Task {
                    let orb = PetOrb.shared
                    guard orb.isFree, orb.mood == .idle, orb.panel?.occlusionState.contains(.visible) == true,
                          let line = await PetCore.shared.remark(on: .quiet), orb.isFree else { return }
                    orb.talk.muse(line)
                }
            }
        }
    }

    /// About its centre. `done`: this size is kept.
    fileprivate func resize(to size: Double, done: Bool) {
        guard let square else { return }
        model.size = PetPlace.size(size)
        let place = PetPlace.of(center: NSPoint(x: square.midX, y: square.midY), on: Self.displays)
        if let next = PetPlace.frame(place, size: model.size, on: Self.displays) { put(next) }
        guard done else { return }
        Prefs.petSize = model.size
        // Never moved by hand, it stays the corner's.
        if Prefs.petPlace != nil { Prefs.petPlace = place }
    }

    // MARK: Face

    private func applyMode() {
        let next = PetMood(mode: OrbAttention.mode(panelMode))
        label()
        guard next != mood else { return }
        mood = next
        model.mood = next
        // Several sessions can finish together, and a trick has its own sound.
        if next == .done, isShown, model.act == nil, model.change == nil, flight == nil, trip == nil, Date().timeIntervalSince(smiled) > 20 {
            smiled = Date()
            PetSound.smile.play()
        }
        wake()
    }

    /// Something came that nobody has to answer. Its own mood and tricks go first.
    func smile() {
        guard isShown, mood == .idle, model.feeling == nil, model.act == nil else { return }
        model.feeling = .done
        wake()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            MainActor.assumeIsolated { if self?.model.feeling == .done { self?.model.feeling = nil } }
        }
    }

    fileprivate func wake() {
        guard isShown else { return }
        if model.mood == .sleeping { model.mood = mood }
        awake = true
        updateMoving()
        after(Self.restAfter) { $0.doze() }
    }

    /// Instead of what was to come next.
    private func after(_ seconds: Double, _ what: @escaping @MainActor (PetOrb) -> Void) {
        rest?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { what(self) } } }
        rest = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func doze() {
        // Its mouth moves for as long as it talks, or Glance does.
        if mood == .speaking || talk.isBusy { return wake() }
        // Not halfway through a yawn.
        guard model.habit == nil else { return after(1) { $0.doze() } }
        awake = false
        if mood == .idle { model.mood = .sleeping }
        guard model.geared else { return updateMoving() }
        // The dragon lies down first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { PetOrb.shared.updateMoving() } }
        after(.random(in: 240...420)) { $0.stir() }
    }

    // MARK: Its own life

    private static let quiet: Set<PetMood> = [.idle, .waiting, .meeting]

    /// Rested, the dragon wakes by itself for a moment, but only for someone who is there to see it.
    private func stir() {
        let input = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard Self.quiet.contains(mood), !Self.isStill, input < 120, !ProcessInfo.processInfo.isLowPowerModeEnabled,
              panel?.occlusionState.contains(.visible) == true else { return after(.random(in: 240...420)) { $0.stir() } }
        wokeItself = true
        wake()
    }

    /// Every few seconds something small, for as long as it moves at all.
    private func live(_ on: Bool) {
        guard on != (life != nil) else { return }
        life?.cancel()
        life = nil
        if model.habit != nil { model.habit = nil }
        guard on else { return }
        var first: [PetHabit] = wokeItself ? [.yawn, .stretch] : []
        wokeItself = false
        life = Task {
            var habits = PetHabits()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(first.isEmpty ? .random(in: 3...8) : 0.6))
                guard !Task.isCancelled else { return }
                guard isAtEase else { continue }
                let now = CACurrentMediaTime()
                if !first.isEmpty { habits.did(first[0], at: now) }
                guard let habit = first.isEmpty ? habits.next(at: now, luck: .random(in: 0..<1)) : first.removeFirst() else { continue }
                let act = PetHabitAct(habit: habit, from: Date())
                model.habit = act
                try? await Task.sleep(for: .seconds(habit.seconds))
                if model.habit == act { model.habit = nil }
            }
        }
    }

    /// Nothing else is going on, and nobody is about to click it.
    private var isAtEase: Bool {
        awake && Self.quiet.contains(mood) && !Self.isStill && !talk.isBusy && !model.isChatting && !model.hovering && !model.held && !box.isOpen && !NeedsYouPanel.shared.isOpen
            && model.act == nil && model.change == nil && model.stance == nil && model.feeling == nil && model.talk == nil
    }

    /// Never behind another window, or with the display asleep.
    private func updateMoving() {
        let moving = awake && isShown && panel?.occlusionState.contains(.visible) == true
        if model.moving != moving { model.moving = moving }
        watch(moving && model.geared)
        live(moving && model.geared)
    }

    /// Stroked with the pointer: it loves that, and a lot of it tickles.
    fileprivate func petted() {
        // It comes to the pointer: a small move there is no stroke, and would end the show.
        guard !talk.isBusy, flight == nil, trip == nil, model.change == nil else { return }
        let now = Date()
        strokes = (now.timeIntervalSince(strokes.last) < 2.6 ? strokes.count + 1 : 1, now)
        guard strokes.count >= 4 else {
            if model.act == nil { Task { await perform(.love) } }
            return
        }
        strokes.count = 0
        // Aloud at most once in 20 seconds.
        guard isFree, now.timeIntervalSince(tickled) > 20 else { return _ = Task { await perform(.laugh) } }
        tickled = now
        Task {
            let line = await PetCore.shared.remark(on: .tickled) ?? "Hey! That tickles!"
            if isFree { talk.play([.say(line, .laughing), .trick(.laugh)]) }
        }
    }

    // MARK: Talking

    private func talked(_ state: PetTalk.State, _ face: PetMood?, _ isChatting: Bool) {
        let was = model.talk != nil || model.isChatting
        model.isAnswering = state == .answering
        model.isChatting = isChatting
        model.talk = switch state {
        case .quiet, .opening: nil
        case .listening: .listening
        case .thinking: .thinking
        case .answering: face ?? .speaking
        }
        wake()
        label()
        // They share one place. After this: the state is not stored yet.
        let isListening = state == .listening, turned = was != (model.talk != nil || isChatting)
        DispatchQueue.main.async { [weak self] in
            if isListening { self?.box.close() }
            if turned { NoticeCards.shared.refresh() }
        }
    }

    fileprivate func refreshTalk() {
        let can = OrbChannelHub.shared.running && Prefs.orbAssistantEnabled
        if model.canTalk != can { model.canTalk = can }
        handle?.setAccessibilityCustomActions(can || model.isChatting
            ? [NSAccessibilityCustomAction(name: model.isChatting ? "Stop talking" : "Talk", target: self, selector: #selector(toggleTalk))] : [])
    }

    @objc @discardableResult fileprivate func toggleTalk() -> Bool {
        box.close()
        NeedsYouPanel.shared.close()
        talk.toggle()
        return true
    }

    private func label() {
        let count = model.count
        let what = model.talk.map(\.words) ?? (count > 0 ? "\(count) \(count == 1 ? "session needs" : "sessions need") you" : OrbAttention.tooltip ?? mood.words)
        refreshTalk()
        handle?.toolTip = "\(Prefs.petName) · \(what)"
        handle?.setAccessibilityLabel("\(Prefs.petName). \(what)")
    }

    // MARK: Clicks

    fileprivate func clicked() {
        if talk.tapped() { return }
        if box.isOpen { return box.close() }
        if NeedsYouPanel.shared.isOpen { return NeedsYouPanel.shared.close() }
        // What the card is about, or the cards put away.
        if OrbAttention.orbClicked() { return }
        if model.count > 0 { NeedsYouPanel.shared.toggle() } else { GlanceTerminalHost.shared.openGlance() }
    }

    fileprivate func showMenu() {
        guard let handle else { return }
        box.close()
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ icon: StudioIcons.Name, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.image = StudioIcon.menuImage(icon)
            menu.addItem(item)
            return item
        }
        refreshTalk()
        if model.canTalk || talk.isChatting { _ = add(talk.isChatting ? "Stop Talking" : "Talk", .mic, #selector(toggleTalk)) }
        let tricks = NSMenu()
        for trick in PetTrick.menu {
            let item = NSMenuItem(title: trick.name, action: #selector(doTrick(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = trick.rawValue
            tricks.addItem(item)
        }
        let all = NSMenuItem(title: "Tricks", action: nil, keyEquivalent: "")
        all.image = StudioIcon.menuImage(.suggest)
        all.submenu = tricks
        menu.addItem(all)
        _ = add(model.geared ? "Power Down" : "Gear Up", .automations, #selector(toggleGear))
        menu.addItem(.separator())
        let needs = add("Needs You", .bell, #selector(openNeedsYou))
        if model.count > 0 { needs.badge = NSMenuItemBadge(count: model.count) }
        _ = add("Catch Me Up", .suggest, #selector(openBrief))
        if let who = NoticeCards.shared.keptFrom { _ = add("Message from \(who)", .chats, #selector(openMessage)) }
        _ = add("Open Glance", .home, #selector(openGlance))
        if StudioFeatures.shared.isOn(.secrets) { _ = add("Secrets…", .lock, #selector(openSecrets)) }
        menu.addItem(.separator())
        _ = add("About \(Prefs.petName)…", .pencil, #selector(openAbout))
        if PetCore.shared.isAllowed { addCore(add("", .automations, #selector(upgradeCore))) }
        _ = add("Hide \(Prefs.petName)", .eye, #selector(hide))
        // Over another app's full screen macOS opens the menu without showing it, while Studio isn't the active app.
        RunLoop.main.perform(inModes: [.eventTracking]) {
            MainActor.assumeIsolated { NSApp.windows.filter { $0.level == .popUpMenu && $0.isVisible }.forEach { $0.orderFrontRegardless() } }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: PetPart.margin, y: PetPart.margin), in: handle)
        // The menu's own tracking swallowed the pointer leaving.
        handle.pointerMayHaveLeft()
    }

    @objc private func toggleGear() {
        let up = !model.geared
        Task { await gear(up) }
    }

    /// Its item in the menu, for where the upgrade is.
    private func addCore(_ item: NSMenuItem) {
        let core = PetCore.shared
        switch core.state {
        case _ where !PetCore.canRun:
            item.title = "Upgrade Pet Core (needs llama.cpp)"
            item.toolTip = "In a terminal: brew install llama.cpp. Then open Glance Studio again."
            item.isEnabled = false
        case .absent, .failed: item.title = "Upgrade Pet Core (\(PetCoreModel.megabytes) MB)…"
        case .downloading(let part):
            item.title = "Upgrading Pet Core… \(Int(part * 100))%"
            item.isEnabled = false
        case .ready:
            item.title = "Upgraded Pet Core"
            item.state = core.isOn ? .on : .off
        }
    }

    @objc private func upgradeCore() {
        if PetCore.shared.state == .ready { return PetCore.shared.toggle() }
        talk.play([.say("Ooh, a new core! Give me a moment.", .curious)])
        PetCore.shared.upgrade { [weak self] worked in
            guard let self, self.isShown, !self.talk.isBusy else { return }
            if worked {
                self.talk.play([.say("Whoa. I feel so much smarter!", .surprised), .trick(.flip)])
            } else if case .failed(let why) = PetCore.shared.state {
                self.talk.muse("The upgrade didn't work: \(why)")
            }
        }
    }

    @objc private func openNeedsYou() { NeedsYouPanel.shared.open() }
    @objc private func openBrief() { show(.brief) }
    @objc private func openMessage() { NoticeCards.shared.again() }
    @objc private func openGlance() { GlanceTerminalHost.shared.openGlance() }
    @objc private func openSecrets() { show(.secrets) }
    @objc private func openAbout() { show(.about) }
    @objc private func doTrick(_ item: NSMenuItem) {
        guard let trick = (item.representedObject as? String).flatMap(PetTrick.init) else { return }
        Task { await perform(trick) }
    }

    @objc private func hide() {
        Prefs.petShown = false
        sync()
    }

    private func show(_ page: PetBox.Page) {
        NeedsYouPanel.shared.close()
        // An answer still to come is said beside the box.
        if [.opening, .listening].contains(talk.state) { talk.end() } else { talk.makeWay() }
        box.show(page)
    }
}

private extension NSView {
    func fill(_ other: NSView) {
        frame = other.bounds
        autoresizingMask = [.width, .height]
    }
}

/// Takes the mouse over the pet: click, drag, its dots and its corner. The view underneath only draws. It is also what
/// VoiceOver meets.
final class PetHandle: NSView {
    private weak var orb: PetOrb?
    private let model: PetModel
    private var part: PetPart?
    private var start = NSPoint.zero
    private var center = NSPoint.zero
    private var size = 0.0
    private var moved = false
    private var stroked: CGFloat = 0
    /// This press caught it in the air: it's no click.
    private var caught = false

    init(orb: PetOrb, model: PetModel) {
        self.orb = orb
        self.model = model
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
                                       owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func part(at point: NSPoint) -> PetPart? {
        PetPart.at(CGPoint(x: point.x - PetPart.margin, y: point.y - PetPart.margin), size: model.size, talks: model.canTalk || model.isChatting)
    }

    /// Only the pet and its three handles, not the glow round it.
    override func hitTest(_ point: NSPoint) -> NSView? { part(at: convert(point, from: superview)) == nil ? nil : self }

    override func mouseDown(with event: NSEvent) {
        // No part, no click: not when it comes up, either.
        guard orb?.ignoresPress() != true else { return part = nil }
        part = part(at: convert(event.locationInWindow, from: nil))
        caught = orb?.grabbed() ?? false
        start = NSEvent.mouseLocation
        let frame = window?.frame ?? .zero
        center = NSPoint(x: frame.midX, y: frame.midY)
        size = model.size
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let by = CGVector(dx: now.x - start.x, dy: now.y - start.y)
        if !moved, hypot(by.dx, by.dy) < 3 { return }
        moved = true
        switch part {
        case .resize: orb?.resize(to: PetPart.size(from: size, dragged: by), done: false)
        case .body: orb?.drag(center: NSPoint(x: center.x + by.dx, y: center.y + by.dy), at: event.timestamp)
        case .menu, .talk, nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { (part, moved) = (nil, false) }
        switch part {
        case .resize: if moved { orb?.resize(to: model.size, done: true) }
        case .body: if moved { orb?.drop(at: event.timestamp) } else if !caught { orb?.clicked() }
        case .talk: if !moved { orb?.toggleTalk() }
        case .menu: if !moved { orb?.showMenu() }
        case nil: break
        }
    }

    override func rightMouseDown(with event: NSEvent) { if orb?.ignoresPress() != true { orb?.showMenu() } }

    override func mouseEntered(with event: NSEvent) {
        model.hovering = true
        stroked = 0
        orb?.refreshTalk()
        orb?.wake()
    }

    override func mouseMoved(with event: NSEvent) {
        let at = convert(event.locationInWindow, from: nil)
        point(at: at)
        model.look = CGVector(dx: max(-1, min(1, (at.x - bounds.midX) / (model.size / 2))), dy: max(-1, min(1, (bounds.midY - at.y) / (model.size / 2))))
        stroked += abs(event.deltaX)
        if stroked > 260 {
            stroked = 0
            orb?.petted()
        }
    }

    override func mouseExited(with event: NSEvent) { left() }

    func pointerMayHaveLeft() {
        if orb?.square?.insetBy(dx: -PetPart.margin, dy: -PetPart.margin).contains(NSEvent.mouseLocation) != true { left() }
    }

    private func left() {
        model.hovering = false
        model.look = .zero
    }

    private func point(at at: NSPoint) {
        switch part(at: at) {
        case .resize:
            if #available(macOS 15, *) { NSCursor.frameResize(position: .bottomRight, directions: .all).set() } else { NSCursor.crosshair.set() }
        case .body, .menu, .talk: NSCursor.pointingHand.set()
        case nil: NSCursor.arrow.set()
        }
    }

    override func accessibilityPerformPress() -> Bool { orb?.clicked(); return true }
    override func accessibilityPerformShowMenu() -> Bool { orb?.showMenu(); return true }
}
