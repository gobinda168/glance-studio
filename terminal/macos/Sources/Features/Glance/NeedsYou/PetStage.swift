import AppKit
import Combine
import GlanceCore
import GlanceKit
import Metal
import QuartzCore

/// The 3D pet, ball and dragon, in a window that lets the mouse through (spec 2026-12-24-pet-3d-design.md). Metal draws it only while it
/// moves, and once after anything about it changed. Out of its window it draws nothing and holds nothing.
@MainActor
final class PetStage: NSView {
    private let model: PetModel
    private let renderer: Pet3DRenderer
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var changes: Set<AnyCancellable> = []
    /// Something changed that no picture shows yet.
    private var isStale = true
    /// Eased: where it looks, and how much a hand squeezes it.
    private var look = CGVector.zero, squeeze = 0.0, last = 0.0
    private var ease = PetDragonEase()
    private static let start = CACurrentMediaTime()

    /// Its shapes and shaders. Before the view: AppKit raises an exception over a view that throws while it is made.
    static func renderer() throws -> Pet3DRenderer {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { throw Pet3DRenderer.NoMetal() }
        return try Pet3DRenderer(shapes: PetShapes(Data(contentsOf: Resources.web.appendingPathComponent("pet-3d/ball.pet"))), library: library, device: device)
    }

    /// Everything only the dragon needs, read in or let go of.
    func setDragon(_ on: Bool) throws {
        try renderer.setDragon(on ? PetDragonShapes(Data(contentsOf: Resources.web.appendingPathComponent("pet-3d/dragon.pet"))) : nil)
        refresh()
    }

    init(model: PetModel, renderer: Pet3DRenderer) {
        self.model = model
        self.renderer = renderer
        super.init(frame: .zero)
        metal.device = renderer.device
        metal.pixelFormat = Pet3DRenderer.format
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        metal.contentsGravity = .center // its window grows for the dragon before the next picture is there
        wantsLayer = true
        setAccessibilityElement(false) // `PetHandle` speaks for it.
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func makeBackingLayer() -> CALayer { metal }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        // The link holds on to its target.
        link?.invalidate()
        link = nil
        changes = []
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        link = displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        // After it: the new value is not stored yet.
        model.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.refresh() }.store(in: &changes)
        // Back from sleep, or on another display.
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window).sink { [weak self] _ in self?.refresh() }.store(in: &changes)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }.store(in: &changes)
        fit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fit()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        fit()
    }

    /// At least twice as fine as the display, where that is coarse: it has thin lines.
    private func fit() {
        let scale = max(window?.backingScaleFactor ?? 2, 2), side = (bounds.width * scale).rounded()
        guard side > 0 else { return }
        metal.contentsScale = scale
        if metal.drawableSize.width != side { metal.drawableSize = CGSize(width: side, height: side) }
        refresh()
    }

    private func refresh() {
        isStale = true
        pace()
    }

    /// With Reduce Motion only the lips move.
    private var isMoving: Bool { model.moving && (!Self.isStill || model.isAnswering || model.mood == .speaking) }
    private static var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func pace() {
        let isQuick = model.act != nil || model.isAnswering || model.change != nil || model.stance != nil || model.habit?.habit == .hover, rate: Float = isQuick ? 60 : 30
        guard let link else { return }
        // Every tick comes by here, and setting either costs something even when it stays the same.
        if link.preferredFrameRateRange.maximum != rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: rate, preferred: rate) }
        let rests = !isMoving && !isStale
        if link.isPaused != rests { link.isPaused = rests }
    }

    @objc private func tick() {
        guard !renderer.isDrawing, let drawable = metal.nextDrawable() else { return }
        isStale = !renderer.draw(picture(at: Date()), to: drawable.texture, field: bounds.width / model.size * 120) { $0.present(drawable) }
        pace()
    }

    private func picture(at date: Date) -> PetPicture {
        let gear = model.gear(at: date), still = Self.isStill, now = model.moment(at: date, reduceMotion: still), moves = model.moving && !still
        let time = CACurrentMediaTime(), soft = moves ? 1 - exp(-min(time - last, 0.1) / 0.09) : 1
        last = time
        look.dx += (model.look.dx - look.dx) * soft
        look.dy += (model.look.dy - look.dy) * soft
        squeeze += ((model.held ? 1 : 0) - squeeze) * soft

        var picture = PetPicture()
        picture.mood = now.face
        picture.pose = PetPose(now.face, at: moves && model.act == nil ? date.timeIntervalSince(model.changed) : nil)
        picture.stance = now.stance
        picture.stance.scale.width *= 1 + 0.06 * squeeze
        picture.stance.scale.height *= 1 - 0.05 * squeeze
        if let act = model.act, !still { picture.act = (act.trick, min(now.time / act.trick.seconds, 1)) }
        picture.look = look
        picture.lips = now.lips
        picture.gear = gear
        guard gear.isDragon else {
            ease = PetDragonEase()
            return picture
        }
        let shows = model.act != nil || model.feeling != nil || model.change != nil
        let dragon = ease.pose(now.face, gear: gear, stance: picture.stance, act: picture.act,
                               habit: still || model.stance != nil ? nil : model.habit.map { ($0.habit, $0.part(at: date)) },
                               gaze: model.gaze, facing: model.facing, mouth: now.lips.map { Double($0.height) },
                               beats: model.stance != nil, jumps: !moves, at: still ? 0.6 : time - Self.start)
        if gear.fires { model.mouth = PetDragonRig(dragon, stance: picture.stance, trick: nil).mouth }
        picture.dragon = dragon
        picture.glow = shows ? 0xFF6A2B : now.face.glow
        picture.embers = moves && gear.p > 0.5 && now.face != .sleeping
        return picture
    }
}
