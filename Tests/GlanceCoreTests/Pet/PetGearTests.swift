import CoreGraphics
import Testing
@testable import GlanceCore

@Suite struct PetGearTests {
  @Test func itStartsAsTheBallAndEndsAsTheDragon() {
    let start = PetGear(at: 0), end = PetGear(at: 1)
    #expect(!start.isDragon && start.morph == 0 && start.rise == 0 && start.cracks.allSatisfy { $0 == 0 })
    #expect(end.isDragon && end.morph == 1 && end.rise == 1 && end.open == 1)
    // Nothing of the show is left over.
    #expect(end.inhale < 1e-9 && end.breath < 1e-9 && !end.fires)
  }

  @Test func theBallIsGoneBeforeItsEyesWouldOpen() {
    for step in 0...1000 {
      let q = Double(step) / 1000
      for up in [true, false] {
        let gear = PetGear(at: PetGear.progress(q, up: up), up: up)
        if gear.isDragon, gear.morph < 1 { #expect(PetGear.face(at: q, up: up) == .sleeping) }
      }
    }
  }

  @Test func offEndsAsTheBallWithoutAFlame() {
    #expect(PetGear.progress(0, up: true) == 0 && PetGear.progress(1, up: true) == 1)
    #expect(PetGear.progress(1, up: false) == 0 && PetGear.progress(0, up: false) == 0.75)
    #expect(PetGear.seconds(up: true) == 7.2 && PetGear.seconds(up: false) == 1.9)
    #expect(PetGear(at: 0.88).fires && !PetGear(at: 0.88, up: false).fires)
  }

  /// Turned round halfway, it goes on from where it is.
  @Test func turningBackNeverJumps() {
    for step in 1..<100 {
      let p = Double(step) / 100
      for up in [true, false] {
        #expect(abs(PetGear.progress(PetGear.start(from: p, up: up), up: up) - p) < 1e-9)
      }
    }
    // From rest the whole show, and without the breath on the way back.
    #expect(PetGear.start(from: 0, up: true) == 0 && PetGear.start(from: 1, up: false) == 0)
  }

  @Test func itStandsStillBeforeAndAfter() {
    for p in [0.0, 1.0] {
      let stance = PetGear(at: p).stance
      #expect(abs(stance.x) < 1e-9 && abs(stance.y) < 1e-9 && abs(stance.scale.width - 1) < 1e-9 && abs(stance.scale.height - 1) < 1e-9)
    }
    #expect(abs(PetGear(at: 0.75).stance.scale.height - 1) < 0.01) // where the way back begins
  }

  @Test func everyMoodHasALook() {
    for mood in PetMood.allCases {
      let look = PetDragonLook(mood)
      #expect((0...1.3).contains(look.lid) && (0.1...1).contains(look.lift) && (0...17).contains(look.jaw) && (0.1...1).contains(look.wings))
    }
    #expect(PetDragonLook(.sleeping).lid == 0 && PetDragonLook(.love).eye == .heart)
  }
}
