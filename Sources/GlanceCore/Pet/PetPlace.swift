import CoreGraphics
import Foundation

/// A display the pet can sit on: an id that stays the same when it is plugged in again, and its area without the menu
/// bar and Dock (AppKit coordinates).
public struct PetDisplay: Equatable, Sendable {
  public let id: String
  public let area: CGRect
  public init(id: String, area: CGRect) { self.id = id; self.area = area }
}

/// Where the user left the pet (spec 2026-12-23-tasks-board-design.md §4): its centre, from its display's lower left. It is
/// kept while that display is away, so the pet goes back when the display returns.
public struct PetPlace: Codable, Equatable, Sendable {
  public var display: String
  public var x: Double
  public var y: Double

  public init(display: String, x: Double, y: Double) { self.display = display; self.x = x; self.y = y }

  public static let sizes: ClosedRange<Double> = 48...160
  public static let defaultSize = 84.0
  public static func size(_ size: Double) -> Double {
    size.isFinite ? min(max(size, sizes.lowerBound), sizes.upperBound).rounded() : defaultSize
  }

  /// The pet's square, whole on its display; on the first (main) one when that is away, at its lower right until moved.
  public static func frame(_ place: PetPlace?, size: Double, on displays: [PetDisplay]) -> CGRect? {
    guard let main = displays.first else { return nil }
    let display = place.flatMap { place in displays.first { $0.id == place.display } } ?? main
    let area = display.area
    let center = place.map { CGPoint(x: area.minX + $0.x, y: area.minY + $0.y) } ?? CGPoint(x: area.maxX - size / 2 - 20, y: area.minY + size / 2 + 20)
    return whole(CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size), in: area)
  }

  /// The place to keep for a pet dropped with its centre here: the display it is on, or the nearest.
  public static func of(center: CGPoint, on displays: [PetDisplay]) -> PetPlace? {
    func away(_ area: CGRect) -> CGFloat {
      hypot(max(area.minX - center.x, 0, center.x - area.maxX), max(area.minY - center.y, 0, center.y - area.maxY))
    }
    guard let display = displays.min(by: { away($0.area) < away($1.area) }) else { return nil }
    return PetPlace(display: display.id, x: center.x - display.area.minX, y: center.y - display.area.minY)
  }

  /// A panel beside the pet, towards the middle of its display; above or below where neither side has room. Its edge
  /// near the pet's own stays put as its height changes. `reach`: how far the dragon's wings go past the pet.
  public static func beside(_ pet: CGRect, size: CGSize, in area: CGRect, gap: CGFloat = 10, reach: CGFloat = 0) -> CGRect {
    let left = pet.minX - gap - reach - size.width, right = pet.maxX + gap + reach
    let fitsLeft = left >= area.minX + 8, fitsRight = right + size.width <= area.maxX - 8
    let low = pet.midY < area.midY
    var origin = CGPoint(x: 0, y: low ? pet.minY : pet.maxY - size.height)
    if fitsLeft, pet.midX > area.midX || !fitsRight {
      origin.x = left
    } else if fitsRight {
      origin.x = right
    } else {
      origin = CGPoint(x: pet.midX - size.width / 2, y: low ? pet.maxY + gap : pet.minY - gap - size.height)
    }
    return whole(CGRect(origin: origin, size: size), in: area.insetBy(dx: 8, dy: 8))
  }

  private static func whole(_ rect: CGRect, in area: CGRect) -> CGRect {
    CGRect(x: max(area.minX, min(rect.minX, area.maxX - rect.width)), y: max(area.minY, min(rect.minY, area.maxY - rect.height)),
           width: rect.width, height: rect.height)
  }
}

/// What of the pet is under the pointer. Points count from its square's lower left.
public enum PetPart: Equatable, Sendable {
  case body, menu, resize, talk

  /// Room round the square for the glow, the count and the two handles.
  public static let margin: CGFloat = 16
  /// More room round that, for a backflip and what flies up from it. Nothing there takes the mouse.
  public static func room(_ size: CGFloat) -> CGFloat { (size * 0.65).rounded(.up) }
  /// The menu's dots at the upper left, the microphone at the lower left and the resize handle at the lower right: 24 pt to
  /// press, however small the pet.
  public static let handle: CGFloat = 24
  public static func menuCenter(_ size: CGFloat) -> CGPoint { CGPoint(x: 8, y: size * 0.92 - 12) }
  public static func talkCenter(_ size: CGFloat) -> CGPoint { CGPoint(x: 8, y: size * 0.02 + 7) }
  public static func resizeCenter(_ size: CGFloat) -> CGPoint { CGPoint(x: size * 0.98 - 7, y: size * 0.02 + 7) }

  /// `talks`: it has its microphone.
  public static func at(_ point: CGPoint, size: CGFloat, talks: Bool = false) -> PetPart? {
    func on(_ center: CGPoint) -> Bool { max(abs(point.x - center.x), abs(point.y - center.y)) <= handle / 2 }
    if on(resizeCenter(size)) { return .resize }
    if on(menuCenter(size)) { return .menu }
    if talks, on(talkCenter(size)) { return .talk }
    return hypot(point.x - size / 2, point.y - size / 2) <= size * 0.46 ? .body : nil
  }

  /// The size after dragging the handle by this much (AppKit: down is negative). The pet grows about its centre.
  public static func size(from start: Double, dragged: CGVector) -> Double {
    PetPlace.size(start + Double(max(dragged.dx, -dragged.dy)) * 2)
  }
}

public enum PetName {
  public static let limit = 24
  public static let standard = "Glance"

  /// One line, at most `limit` characters; empty is "Glance".
  public static func clean(_ text: String) -> String {
    let line = String(text.map { $0.isNewline || $0 == "\t" ? " " : $0 }).trimmingCharacters(in: .whitespaces)
    return line.isEmpty ? standard : String(line.prefix(limit)).trimmingCharacters(in: .whitespaces)
  }
}
