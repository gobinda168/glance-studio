import CoreGraphics
import Foundation

/// Two left and two right clicks, quickly, on one empty spot: the pet is called there.
public struct PetCall: Sendable {
  /// What a press landed on. `menu` is a menu's edge; one of its items is `taken`.
  public enum Under: Sendable { case empty, taken, menu, unsure }

  public struct Press: Sendable {
    public let right: Bool
    public let at: CGPoint
    public let time: TimeInterval
    public init(right: Bool, at: CGPoint, time: TimeInterval) { (self.right, self.at, self.time) = (right, at, time) }
  }

  private var presses: [Press] = []
  public init() {}

  /// True when this press completes it.
  public mutating func add(_ press: Press, on under: Under) -> Bool {
    presses.removeAll { press.time - $0.time > 1.2 || hypot($0.at.x - press.at.x, $0.at.y - press.at.y) > 24 }
    // The menu its own right click opened doesn't count against it.
    guard under == .empty || under == .menu && !presses.isEmpty else { presses = []; return false }
    presses.append(press)
    guard presses.count(where: \.right) >= 2, presses.count(where: { !$0.right }) >= 2 else { return false }
    presses = []
    return true
  }
}

/// Its way there when called: one arc, leaning into it, whole on that display (y up).
public struct PetTrip: Sendable {
  public let seconds: Double
  private let from, to: CGPoint, top: Double, rise: Double, lean: Double

  public init(from: CGPoint, to: CGPoint, size: Double, in area: CGRect) {
    let room = area.insetBy(dx: size / 2, dy: size / 2)
    self.from = from
    self.to = CGPoint(x: min(max(to.x, room.minX), room.maxX), y: min(max(to.y, room.minY), room.maxY))
    let far = hypot(self.to.x - from.x, self.to.y - from.y)
    seconds = min(max(0.26 + far * 0.00042, 0.32), 0.85)
    (top, rise, lean) = (room.maxY, min(far * 0.14, 90), min(max((self.to.x - from.x) / 12, -26), 26))
  }

  public func center(at p: Double) -> CGPoint {
    if p >= 1 { return to }
    let k = p < 0.5 ? 4 * p * p * p : 1 - pow(2 - 2 * p, 3) / 2
    return CGPoint(x: mix(from.x, to.x, k), y: min(max(top, from.y), mix(from.y, to.y, k) + hump(p) * rise))
  }

  public func stance(at p: Double) -> PetStance {
    let k = p <= 0 || p >= 1 ? 0 : hump(p)
    return PetStance(tilt: lean * k, scale: CGSize(width: 1 - 0.07 * k, height: 1 + 0.08 * k), ears: CGSize(width: -lean * k, height: -lean * k))
  }
}
