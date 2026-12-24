import GlanceCore
import GlanceKit
import SwiftUI

/// What lies over the 3D pet (`PetStage`): its badge, its handles, and what goes up from it.
struct PetView: View {
    @ObservedObject var model: PetModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let square = model.size / 120
        ZStack {
            // Metal's picture takes no clicks by itself, and a clear window lets them through.
            Circle().fill(.black.opacity(0.01)).frame(width: 110 * square, height: 110 * square)
            if let act = model.act, let puff = act.trick.puff, !reduceMotion {
                TimelineView(.animation) { context in
                    Canvas { canvas, size in PetPuffs(kind: puff, seconds: act.trick.seconds, time: context.date.timeIntervalSince(act.from)).draw(in: canvas, size: size, unit: square) }
                }
            }
            if !model.geared, model.change == nil, model.act == nil, model.face(at: nil) == .meeting { PetClock(unit: square) }
            ZStack(alignment: .topLeading) {
                if model.count > 0 { badge }
                handles
            }
            .frame(width: model.size + 2 * PetPart.margin, height: model.size + 2 * PetPart.margin, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true) // `PetHandle` speaks for it.
    }

    private var badge: some View {
        Text(model.count > 99 ? "99+" : "\(model.count)")
            .font(.studio(11, .bold)).monospacedDigit()
            .foregroundStyle(StudioColors.onCoral)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(Capsule().fill(StudioColors.coral))
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .frame(width: model.size + 2 * PetPart.margin, alignment: .trailing)
            // The dragon has a wing there: at its feet, clear of the handle in the corner.
            .offset(x: -PetPart.margin + (model.geared ? max(model.size * 0.25, 24) : 4), y: PetPart.margin + model.size * (model.geared ? 0.78 : 0.1))
    }

    /// The menu's dots, its microphone and the corner that resizes it, while the pointer is near. The microphone stays for as long
    /// as they chat.
    private var handles: some View {
        let menu = PetPart.menuCenter(model.size), corner = PetPart.resizeCenter(model.size), talk = PetPart.talkCenter(model.size)
        return ZStack(alignment: .topLeading) {
            StudioIcon(.more, size: 12).foregroundStyle(StudioColors.ink)
                .frame(width: 22, height: 22)
                .modifier(PetHandleLook())
                .position(x: PetPart.margin + menu.x, y: PetPart.margin + model.size - menu.y)
                .opacity(model.hovering ? 1 : 0)
            if model.canTalk || model.isChatting {
                StudioIcon(.mic, size: 12).foregroundStyle(model.isChatting ? StudioColors.onCoral : StudioColors.ink)
                    .frame(width: 22, height: 22)
                    .modifier(PetHandleLook(fill: model.isChatting ? StudioColors.coral : StudioColors.solid))
                    .position(x: PetPart.margin + talk.x, y: PetPart.margin + model.size - talk.y)
                    .opacity(model.hovering || model.isChatting ? 1 : 0)
            }
            Color.clear.frame(width: 14, height: 14)
                .modifier(PetHandleLook())
                .position(x: PetPart.margin + corner.x, y: PetPart.margin + model.size - corner.y)
                .opacity(model.hovering ? 1 : 0)
        }
        .frame(width: model.size + 2 * PetPart.margin, height: model.size + 2 * PetPart.margin)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.hovering)
    }
}

private struct PetHandleLook: ViewModifier {
    var fill = StudioColors.solid
    func body(content: Content) -> some View {
        content.background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(StudioColors.line3, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
    }
}

/// A meeting is due: a clock at its foot, so that colour isn't the only signal.
private struct PetClock: View {
    /// Points to one of the pet's 120.
    let unit: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.957, green: 0.941, blue: 0.918)).frame(width: 26, height: 26)
            Path(SVGPath.cgPath("M13 5.5v8l5 3")).stroke(Color(red: 0.169, green: 0.071, blue: 0.039), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                .frame(width: 26, height: 26)
        }
        .scaleEffect(unit)
        .offset(x: 35 * unit, y: 37 * unit)
    }
}

/// Hearts, stars or notes that go up from it during a trick.
private struct PetPuffs {
    let kind: PetTrick.Puff
    /// How long the trick is, and how far into it this is.
    let seconds, time: Double

    // On a 24-unit square, about its centre.
    private static let heart = path("M0 8C-10 1 -8 -7 -3.5 -7c2 0 3 1.5 3.5 3c.5 -1.5 1.5 -3 3.5 -3c4.5 0 6.5 8 -3.5 15z")
    private static let star = path("M0 -9l2.7 6l6.3 .6l-4.8 4.2l1.5 6.2l-5.7 -3.4l-5.7 3.4l1.5 -6.2l-4.8 -4.2l6.3 -.6z")
    private static let note = path("M-3 6a3 2.5 0 1 1 -2 -2.4V-7l10 -2v11a3 2.5 0 1 1 -2 -2.4V-5l-6 1.2z")

    func draw(in canvas: GraphicsContext, size: CGSize, unit: CGFloat) {
        var canvas = canvas
        canvas.translateBy(x: size.width / 2, y: size.height / 2)
        canvas.scaleBy(x: unit, y: unit)
        canvas.translateBy(x: -60, y: -60)
        let life = 1.1, count = Int((seconds / 0.42).rounded())
        for index in 0..<count {
            let p = (time - (seconds - life) * Double(index) / Double(max(count - 1, 1))) / life
            guard p > 0, p < 1 else { continue }
            let place = Double((index * 37 + 11) % 60) / 60, up = 1 - (1 - p) * (1 - p)
            var puff = canvas
            puff.translateBy(x: 34 + 56 * place + (place - 0.5) * 40 * up, y: 24 - 74 * up)
            puff.scaleBy(x: 0.55 + 0.55 * up, y: 0.55 + 0.55 * up)
            puff.opacity = min(p / 0.25, (1 - p) / 0.75)
            switch kind {
            case .heart: puff.fill(Self.heart, with: .color(Self.rgb(0xEF4A63)))
            case .star: puff.fill(Self.star, with: .color(Self.rgb(0xF2C14E)))
            case .note: puff.fill(Self.note, with: .color(Self.rgb(0xF4F0EA)))
            }
        }
    }

    private static func path(_ data: String) -> Path { Path(SVGPath.cgPath(data)) }
    private static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
