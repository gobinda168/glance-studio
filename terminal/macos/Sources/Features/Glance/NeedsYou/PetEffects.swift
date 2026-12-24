import GlanceCore
import SwiftUI

/// The light round the pet while it turns into the dragon, or back (the prototype's `petgear.js`): the charge and the burst behind it, its
/// flame and the sparks it draws in before it. `PetOrb` has these only for as long as that takes.
struct PetEffects: View {
    let model: PetModel
    let isFront: Bool

    var body: some View {
        TimelineView(.animation) { context in
            Canvas { canvas, size in
                let gear = model.gear(at: context.date), p = gear.p, unit = model.size / 120
                var c = canvas
                c.translateBy(x: size.width / 2, y: size.height / 2)
                c.scaleBy(x: unit, y: unit)
                c.translateBy(x: -60, y: -60)
                if isFront {
                    if gear.fires { Self.fire(c, from: model.mouth, way: model.facing < 0 ? -1 : 1, gear.exhale) }
                    Self.sparks(c, p)
                } else {
                    if p < 0.53 { Self.charge(c, p, gear.stance) }
                    Self.burst(c, p)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Three trails wind up round the ball, and fly apart when it breaks open.
    private static func charge(_ canvas: GraphicsContext, _ p: Double, _ stance: PetStance) {
        let heat = ease(p, 0, 0.2), release = ease(p, 0.19, 0.53)
        var c = canvas
        c.translateBy(x: 60 + stance.x, y: 66 - stance.y)
        c.opacity = 0.65 * ease(p, 0, 0.14) * (1 - release)
        glow(c, 0, -12, 124 + 58 * release, [(0, 0x671B3E, 0.9), (0.4, 0x671437, 0.68), (0.71, 0x721426, 0.235), (1, 0x6C1534, 0)])
        glow(c, 0, 0, 78 + 52 * heat, [(0, 0xFFF2B4, 1), (0.34, 0xFFB536, 1), (0.58, 0xFF4617, 0.49), (1, 0xFF2A08, 0)])
        let r = 77 - 26 * heat + release * 99
        c.addFilter(.shadow(color: rgb(0xFF7500), radius: 4.5))
        for i in 0..<3 {
            var turned = c
            turned.rotate(by: .radians(Double(i) * 2 * .pi / 3 + p * (8 + 21 * p)))
            turned.fill(Path { path in
                path.move(to: CGPoint(x: r, y: 0))
                path.addCurve(to: CGPoint(x: -0.74 * r, y: -r), control1: CGPoint(x: r, y: -0.65 * r), control2: CGPoint(x: 0.37 * r, y: -1.23 * r))
                path.addCurve(to: CGPoint(x: r - 6 * heat, y: 0), control1: CGPoint(x: 0.2 * r, y: -1.12 * r), control2: CGPoint(x: 0.94 * r, y: -0.6 * r))
                path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: r - 2, y: 17))
            }, with: .color(rgb(0xFFEE9E)))
            turned.fill(oval(r - 2, 0, 2.6, 6), with: .color(rgb(0xFFFDF6)))
        }
    }

    /// A ring of light and a spray of embers, as its wings snap open.
    private static func burst(_ canvas: GraphicsContext, _ p: Double) {
        let q = part(p, 0.683, 0.855)
        guard q > 0, q < 1 else { return }
        var c = canvas
        c.translateBy(x: 60, y: 58)
        c.addFilter(.shadow(color: rgb(0xFF5715), radius: 2))
        let wave = 1 - pow(1 - q, 3), radius = 37 + 120 * wave
        c.opacity = (1 - q) * (1 - q)
        c.stroke(oval(0, 0, radius, radius), with: .color(rgb(0xFFCE53)), lineWidth: 0.8 + 4 * (1 - wave))
        for i in 0..<42 {
            let angle = Double(i) * 2.4, far = radius * (0.6 + 0.55 * PetEmbers.random(i))
            var spark = c
            spark.opacity = hump(pow(q, 0.6)) * (0.54 + 0.46 * PetEmbers.random(i + 3))
            spark.translateBy(x: cos(angle) * far, y: sin(angle) * far - 16 * q)
            spark.rotate(by: .radians(angle))
            spark.fill(oval(0, 0, 2 + 24 * (1 - q) * PetEmbers.random(i + 6), 0.5 + PetEmbers.random(i)), with: .color(rgb(i % 3 == 0 ? 0xFFFBD8 : 0xFFB535)))
        }
    }

    /// A white core at its mouth, with ribbons of cooling flame that peel off and rise.
    private static func fire(_ canvas: GraphicsContext, from mouth: CGPoint, way: Double, _ p: Double) {
        let reach = ease(p, 0, 0.32), fade = 1 - ease(p, 0.65, 1)
        var c = canvas
        c.translateBy(x: mouth.x, y: mouth.y)
        c.scaleBy(x: -way, y: 1)
        c.rotate(by: .radians(-0.44))
        c.opacity = fade * reach
        glow(c, 4, 0, 36, [(0, 0xFFFDE3, 1), (0.2, 0xFFC843, 0.79), (1, 0xFF4E12, 0)])
        glow(c, 76, -8, 62, [(0, 0xFFAE29, 0.73), (0.4, 0xFF7916, 0.47), (1, 0xFF3510, 0)])
        c.scaleBy(x: 0.12 + 0.88 * reach, y: 0.2 + 0.8 * fade)
        var hot = c
        hot.addFilter(.shadow(color: rgb(0xFF5C0A), radius: 3))
        plume(hot, 117, 32, 1, p, [(0, 0xFFEB5B, 1), (1 / 3, 0xFF8213, 1), (2 / 3, 0xFE3606, 1), (1, 0xFF4511, 0)])
        for i in 0..<10 {
            let u = PetEmbers.fraction(p * 2.3 + Double(i) * 0.37), d = 41 + u * 76, w = (8 + u * 26) * (i % 2 == 1 ? -1 : 1)
            var ribbon = c
            ribbon.opacity = reach * fade * hump(u)
            ribbon.fill(Path { path in
                path.move(to: CGPoint(x: d - 38, y: w * 0.25 - 5))
                path.addQuadCurve(to: CGPoint(x: d + 11, y: w - 10 - 17 * u), control: CGPoint(x: d - 4, y: w - 2))
                path.addQuadCurve(to: CGPoint(x: d - 38, y: w * 0.25 - 5), control: CGPoint(x: d - 1, y: w * 0.4 - 12))
            }, with: .color(rgb(i % 3 == 0 ? 0xFFC12E : 0xFF7315)))
        }
        plume(c, 107, 23, -3, p, [(0, 0xFFFAAD, 1), (1 / 3, 0xFFD531, 1), (2 / 3, 0xFF9412, 1), (1, 0xFF5F11, 0)])
        plume(c, 98, 13, 4, p, [(0, 0xFFFFFF, 1), (1 / 3, 0xFFF9C9, 1), (2 / 3, 0xFFED6D, 1), (1, 0xFFB10C, 0)])
        for i in 0..<22 {
            let u = PetEmbers.fraction(p * 2.5 + PetEmbers.random(i))
            var spark = c
            spark.opacity = fade * reach * hump(u)
            spark.translateBy(x: 25 + u * 102, y: (PetEmbers.random(i + 6) - 0.5) * u * 92 - u * u * 15)
            spark.rotate(by: .radians(-0.35))
            spark.fill(oval(0, 0, 1 + PetEmbers.random(i) * 3, 0.78), with: .color(rgb(i % 3 == 0 ? 0xFFF9CF : 0xFFCE45)))
        }
    }

    private static func plume(_ c: GraphicsContext, _ long: Double, _ wide: Double, _ offset: Double, _ p: Double, _ colors: [(Double, Int, Double)]) {
        c.fill(Path { path in
            path.move(to: CGPoint(x: -3, y: 0))
            for side in [-1.0, 1] {
                for i in 0...48 {
                    let u = side < 0 ? Double(i) / 48 : 1 - Double(i) / 48, phase = 13 * u - 27 * p + offset
                    let spread = (3 + wide * pow(u, 1.4)) * (1 - pow(u, 5)) * (1 + 0.25 * sin(phase * 1.8 + side))
                    path.addLine(to: CGPoint(x: u * long, y: (offset - 11) * u * u + 3 * sin(phase) * u + side * spread))
                }
            }
            path.closeSubpath()
        }, with: .linearGradient(gradient(colors), startPoint: .zero, endPoint: CGPoint(x: long, y: 0)))
    }

    /// Light drawn in as it charges.
    private static func sparks(_ canvas: GraphicsContext, _ p: Double) {
        for i in 0..<18 {
            let q = part(p, 0.012 * Double(i), 0.16 + 0.012 * Double(i)), angle = Double(i) * 2.4 + q, r = 40 + 70 * (1 - q * q)
            guard q > 0, q < 1 else { continue }
            var c = canvas
            c.opacity = hump(q)
            c.fill(oval(60 + r * cos(angle), 66 + r * sin(angle), 1.7, 1.7), with: .color(rgb(0xFFD59A)))
        }
    }

    private static func glow(_ c: GraphicsContext, _ x: Double, _ y: Double, _ radius: Double, _ stops: [(Double, Int, Double)]) {
        c.fill(oval(x, y, radius, radius), with: .radialGradient(gradient(stops), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius))
    }

    private static func gradient(_ stops: [(Double, Int, Double)]) -> Gradient { Gradient(stops: stops.map { .init(color: rgb($0.1, $0.2), location: $0.0) }) }
    private static func oval(_ x: Double, _ y: Double, _ a: Double, _ b: Double) -> Path { Path(ellipseIn: CGRect(x: x - a, y: y - b, width: 2 * a, height: 2 * b)) }
    private static func rgb(_ hex: Int, _ alpha: Double = 1) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
    private static func part(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }
    private static func ease(_ p: Double, _ a: Double, _ b: Double) -> Double { (1 - cos(.pi * part(p, a, b))) / 2 }
    private static func hump(_ p: Double) -> Double { sin(.pi * min(max(p, 0), 1)) }
}
