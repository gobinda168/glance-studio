import CoreGraphics
import Testing
@testable import GlanceCore

@Suite struct PetCallTests {
  /// "LRLR": a press every `gap` seconds; the number of times it was called.
  private func calls(_ presses: String, gap: Double = 0.2, step: CGFloat = 0, on under: [PetCall.Under] = []) -> Int {
    var call = PetCall()
    return presses.enumerated().filter { index, key in
      call.add(.init(right: key == "R", at: CGPoint(x: CGFloat(index) * step, y: 0), time: Double(index) * gap), on: index < under.count ? under[index] : .empty)
    }.count
  }

  @Test func twoOfEachInAnyOrder() {
    for keys in ["LRLR", "RLRL", "LLRR", "RRLL", "LRRL"] { #expect(calls(keys) == 1) }
    #expect(calls("LRL") == 0 && calls("LLLLLL") == 0 && calls("RRRRRR") == 0)
    #expect(calls("LRLRLRLR") == 2)
  }

  @Test func quicklyAndInOnePlace() {
    #expect(calls("LRLR", gap: 0.39) == 1 && calls("LRLR", gap: 0.5) == 0)
    #expect(calls("LRLR", step: 7) == 1 && calls("LRLR", step: 12) == 0)
  }

  @Test func onlyWhereNothingTakesTheClick() {
    for under in [PetCall.Under.taken, .unsure] {
      for index in 0..<4 {
        var all = [PetCall.Under](repeating: .empty, count: 4)
        all[index] = under
        #expect(calls("LRLR", on: all) == 0)
      }
    }
  }

  @Test func itsOwnMenuIsPartOfIt() {
    #expect(calls("LRLR", on: [.empty, .empty, .menu, .empty]) == 1)
    // A menu that was there already is not.
    #expect(calls("LRLR", on: [.menu, .empty, .empty, .empty]) == 0)
    // Nor is one of its items, which the click chooses.
    #expect(calls("LRLR", on: [.empty, .empty, .taken, .empty]) == 0)
  }

  @Test func theTripEndsWhereItWasCalledAndStaysOnTheDisplay() {
    let area = CGRect(x: 0, y: 0, width: 1440, height: 860)
    let trip = PetTrip(from: CGPoint(x: 1380, y: 60), to: CGPoint(x: 300, y: 850), size: 84, in: area)
    #expect(trip.center(at: 0) == CGPoint(x: 1380, y: 60) && trip.center(at: 1) == CGPoint(x: 300, y: 818))
    #expect((0.32...0.85).contains(trip.seconds) && trip.stance(at: 0) == PetStance() )
    for step in 0...50 { #expect(area.insetBy(dx: 42, dy: 42).insetBy(dx: -0.01, dy: -0.01).contains(trip.center(at: Double(step) / 50))) }
  }
}
