import CoreGraphics
import GlanceCore

/// The painted part of the 3D pet's face, laid over the front of the ball: everything but its round eyes, which are real beads
/// (`PetRig`). On the pet's 120 units with y down; the picture's middle is the ball's, at 60, 66.
struct PetFace: Equatable {
  let mood: PetMood
  /// The talking mouth when no voice says how wide it is.
  let talk: CGSize
  /// The voice's: half its width, and how open.
  let lips: CGSize?

  static let side = 512
  private static let ink = color(0x2B120A), pink = color(0xFF8A86)

  func paint(_ c: CGContext) {
    c.setFillColor(Self.ink)
    c.setStrokeColor(Self.ink)
    for (x, kind) in [(45.0, mood.eyes), (75, mood.rightEye)] {
      c.saveGState()
      c.translateBy(x: x, y: 62)
      switch kind {
      case .open, .wide, .huge: break
      case .happy: line(PetMood.happyEye, 4, c)
      case .shut: line(PetMood.shutEye, 4, c)
      case .crossed: line(PetMood.crossedEye, 4, c)
      case .spiral: line(PetMood.spiralEye, 2.8, c)
      case .squeezed:
        c.scaleBy(x: x < 60 ? 1 : -1, y: 1)
        line(PetMood.squeezedEye, 4, c)
      case .half:
        fill(PetMood.halfEye, c)
        line(PetMood.lidLine, 3, c)
      case .heart:
        c.setFillColor(Self.color(0xC01836))
        fill(PetMood.heartEye, c)
      }
      c.restoreGState()
    }
    if let brows = mood.brows { line(brows, 3, c) }
    if let lips {
      speak(half: lips.width, open: lips.height, c)
    } else if let mouth = mood.mouth {
      if mood == .laughing || mood == .surprised { fill(mouth, c) }
      line(mouth, 3, c)
      if mood == .dead {
        c.setFillColor(Self.pink)
        fill(PetMood.tongue, c)
      }
    } else {
      c.fillEllipse(in: CGRect(x: 60 - 5 * talk.width, y: 79 - 4.5 * talk.height, width: 10 * talk.width, height: 9 * talk.height))
    }
  }

  private func speak(half a: CGFloat, open b: CGFloat, _ c: CGContext) {
    c.move(to: CGPoint(x: 60 - a, y: 77))
    guard b >= 0.5 else {
      c.addQuadCurve(to: CGPoint(x: 60 + a, y: 77), control: CGPoint(x: 60, y: 79.5))
      c.setLineWidth(3)
      return c.strokePath()
    }
    c.addCurve(to: CGPoint(x: 60 + a, y: 77), control1: CGPoint(x: 60 - 0.7 * a, y: 77 - 0.8 * b), control2: CGPoint(x: 60 + 0.7 * a, y: 77 - 0.8 * b))
    c.addCurve(to: CGPoint(x: 60 - a, y: 77), control1: CGPoint(x: 60 + 0.8 * a, y: 77 + 1.7 * b), control2: CGPoint(x: 60 - 0.8 * a, y: 77 + 1.7 * b))
    c.closePath()
    c.setLineWidth(2)
    c.drawPath(using: .fillStroke)
    guard b > 3 else { return }
    c.move(to: CGPoint(x: 60 - a / 2, y: 77 + 0.95 * b))
    c.addQuadCurve(to: CGPoint(x: 60 + a / 2, y: 77 + 0.95 * b), control: CGPoint(x: 60, y: 77 + 0.25 * b))
    c.addQuadCurve(to: CGPoint(x: 60 - a / 2, y: 77 + 0.95 * b), control: CGPoint(x: 60, y: 77 + 1.45 * b))
    c.setFillColor(Self.pink)
    c.fillPath()
  }

  private func line(_ data: String, _ width: CGFloat, _ c: CGContext) {
    c.addPath(SVGPath.cgPath(data))
    c.setLineWidth(width)
    c.strokePath()
  }

  private func fill(_ data: String, _ c: CGContext) {
    c.addPath(SVGPath.cgPath(data))
    c.fillPath()
  }

  /// The light in its cracks as it turns into the dragon: how far each has run.
  static func paint(cracks: [Double], _ c: CGContext) {
    for (data, run) in zip(PetGear.crackLines, cracks) where run > 0 {
      // All of them at one pace: the longest is 38 units.
      let part = SVGPath.cgPath(data).copy(dashingWithPhase: 0, lengths: [max(40 * run, 0.01), 99])
      for (width, alpha) in [(4.4, 0.45), (2, 1.0)] {
        c.addPath(part)
        c.setStrokeColor(color(0xFFB24A).copy(alpha: alpha)!)
        c.setLineWidth(width)
        c.strokePath()
      }
    }
  }

  static func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1)
  }
}

extension SVGPath {
  /// The lines of `d="…"`, y as they have it.
  public static func cgPath(_ data: String) -> CGPath {
    let path = CGMutablePath()
    func point(_ p: Point) -> CGPoint { CGPoint(x: p.x, y: p.y) }
    for segment in parse(data) ?? [] {
      switch segment {
      case .move(let p): path.move(to: point(p))
      case .line(let p): path.addLine(to: point(p))
      case .curve(let a, let b, let end): path.addCurve(to: point(end), control1: point(a), control2: point(b))
      case .close: path.closeSubpath()
      }
    }
    return path
  }
}

private extension CGPath {
  /// Of lines without curves.
  var length: CGFloat {
    var total: CGFloat = 0, last = CGPoint.zero
    applyWithBlock { element in
      let to = element.pointee.points[0]
      if element.pointee.type == .addLineToPoint { total += hypot(to.x - last.x, to.y - last.y) }
      if element.pointee.type != .closeSubpath { last = to }
    }
    return total
  }
}
