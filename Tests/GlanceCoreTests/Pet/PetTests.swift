import CoreGraphics
import Foundation
import Testing
@testable import GlanceCore

@Suite struct PetTests {
  let main = PetDisplay(id: "A", area: CGRect(x: 0, y: 0, width: 1440, height: 870))
  /// To the left of the main one, and higher: its coordinates are negative.
  let side = PetDisplay(id: "B", area: CGRect(x: -1920, y: 200, width: 1920, height: 1050))

  @Test func itStartsAtTheMainDisplaysLowerRight() {
    #expect(PetPlace.frame(nil, size: 84, on: [main, side]) == CGRect(x: 1336, y: 20, width: 84, height: 84))
    #expect(PetPlace.frame(nil, size: 84, on: []) == nil)
  }

  @Test func itComesBackWhenItsDisplayDoes() throws {
    let place = try #require(PetPlace.of(center: CGPoint(x: -1000, y: 900), on: [main, side]))
    #expect(place == PetPlace(display: "B", x: 920, y: 700))
    let there = PetPlace.frame(place, size: 100, on: [main, side])
    #expect(there == CGRect(x: -1050, y: 850, width: 100, height: 100))
    let away = try #require(PetPlace.frame(place, size: 100, on: [main]))
    #expect(main.area.contains(away))
    #expect(PetPlace.frame(place, size: 100, on: [main, side]) == there)
    // The display comes back on the other side: the same spot on it.
    let moved = PetDisplay(id: "B", area: side.area.offsetBy(dx: 3360, dy: 0))
    #expect(PetPlace.frame(place, size: 100, on: [main, moved]) == there?.offsetBy(dx: 3360, dy: 0))
  }

  @Test func itIsAlwaysWholeOnADisplay() throws {
    for center in [CGPoint(x: -5000, y: 5000), CGPoint(x: 1439, y: 1), CGPoint(x: 700, y: -300)] {
      let place = PetPlace.of(center: center, on: [main, side])
      let frame = try #require(PetPlace.frame(place, size: 160, on: [main, side]))
      #expect(main.area.contains(frame) || side.area.contains(frame))
    }
    #expect(PetPlace.of(center: CGPoint(x: 700, y: -300), on: [main, side])?.display == "A")
    #expect([10, 84.4, 900, .nan].map(PetPlace.size) == [48, 84, 160, 84])
  }

  @Test func aPanelOpensTowardsTheMiddleAndStaysOnTheDisplay() {
    let size = CGSize(width: 456, height: 600)
    let right = CGRect(x: 1336, y: 20, width: 84, height: 84), left = CGRect(x: 10, y: 780, width: 84, height: 84)
    #expect(PetPlace.beside(right, size: size, in: main.area) == CGRect(x: 870, y: 20, width: 456, height: 600))
    #expect(PetPlace.beside(left, size: size, in: main.area).origin == CGPoint(x: 104, y: 262))
    // Low on the screen it grows up, its lower edge staying where it is.
    #expect(PetPlace.beside(right, size: CGSize(width: 456, height: 300), in: main.area).minY == 20)
    let narrow = CGRect(x: 0, y: 0, width: 700, height: 870), middle = CGRect(x: 300, y: 100, width: 84, height: 84)
    let above = PetPlace.beside(middle, size: size, in: narrow)
    #expect(above.minY == 194 && !above.intersects(middle))
    for pet in [right, left, middle] { #expect(main.area.contains(PetPlace.beside(pet, size: CGSize(width: 456, height: 850), in: main.area))) }
  }

  /// The user couldn't resize the first one: both handles must win over the body and be 24 pt at every size.
  @Test func bothHandlesCanBePressedAtEverySize() {
    for size in [48.0, 84, 160] {
      for (part, center) in [(PetPart.resize, PetPart.resizeCenter(size)), (.menu, PetPart.menuCenter(size))] {
        for (dx, dy) in [(0.0, 0.0), (11, 11), (-11, -11)] {
          let point = CGPoint(x: center.x + dx, y: center.y + dy)
          #expect(PetPart.at(point, size: size) == part)
          let room = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: -PetPart.margin, dy: -PetPart.margin)
          #expect(room.contains(point))
        }
      }
      #expect(PetPart.at(CGPoint(x: size / 2, y: size / 2), size: size) == .body)
      #expect(PetPart.at(PetPart.talkCenter(size), size: size, talks: true) == .talk)
      #expect(PetPart.at(PetPart.talkCenter(size), size: size) != .talk)
      #expect(PetPart.at(CGPoint(x: size + 8, y: size + 8), size: size) == nil)
    }
    #expect(PetPart.size(from: 84, dragged: CGVector(dx: 10, dy: -4)) == 104)
    #expect(PetPart.size(from: 84, dragged: CGVector(dx: -30, dy: 30)) == 48)
    #expect(PetPart.size(from: 84, dragged: CGVector(dx: 0, dy: -500)) == 160)
  }

  @Test func itsNameIsOneShortLine() {
    #expect(PetName.clean("  Momo\nthe  second ") == "Momo the  second")
    #expect(PetName.clean(" \n ") == "Glance")
    #expect(PetName.clean(String(repeating: "a", count: 40)).count == 24)
  }

  @Test func everyFaceCanBeDrawn() {
    for mood in PetMood.allCases {
      for path in [mood.mouth, mood.brows].compactMap({ $0 }) + PetMood.ears
        + [PetMood.happyEye, PetMood.shutEye, PetMood.heartEye, PetMood.squeezedEye, PetMood.halfEye, PetMood.lidLine, PetMood.spiralEye, PetMood.crossedEye, PetMood.tongue] {
        #expect(SVGPath.parse(path) != nil, "\(mood): \(path)")
      }
    }
    #expect(["working", "waiting", "something new"].map(PetMood.init(mode:)) == [.thinking, .waiting, .idle])
  }

  @Test func itMovesAndComesToRest() {
    for mood in PetMood.allCases {
      for step in 0..<400 {
        let pose = PetPose(mood, at: Double(step) / 30)
        #expect(pose.lids > 0 && pose.lids <= 1 && (0...9.001).contains(pose.lift))
        #expect(abs(pose.scale.width - 1) <= 0.051 && abs(pose.scale.height - 1) <= 0.071)
      }
      let rest = PetPose(mood)
      #expect(rest.ring == nil && rest.lift == 0 && rest.lids == 1)
    }
    #expect(PetPose(.waiting, at: 3.2 * 0.87).lift > 8.9)
  }

  @Test func aCardStaysClearOfTheWings() {
    let area = CGRect(x: 0, y: 0, width: 1440, height: 860), pet = CGRect(x: 700, y: 300, width: 84, height: 84), card = CGSize(width: 300, height: 200)
    let plain = PetPlace.beside(pet, size: card, in: area), geared = PetPlace.beside(pet, size: card, in: area, reach: 67)
    #expect(plain.maxX == pet.minX - 10 && geared.maxX == pet.minX - 77)
    #expect(area.contains(PetPlace.beside(CGRect(x: 0, y: 0, width: 160, height: 160), size: card, in: area, reach: 128)))
  }
}
