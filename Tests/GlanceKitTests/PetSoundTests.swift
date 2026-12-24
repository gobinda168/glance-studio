import AVFoundation
import Testing
@testable import GlanceCore
@testable import GlanceKit

struct PetSoundTests {
  private func seconds(_ sound: PetSound) throws -> Double {
    let file = try AVAudioFile(forReading: sound.url)
    return Double(file.length) / file.fileFormat.sampleRate
  }

  /// Every trick has one, and it doesn't go on long after the trick.
  @Test(arguments: PetTrick.allCases) func tricksHaveTheirSound(_ trick: PetTrick) throws {
    let seconds = try seconds(.trick(trick))
    #expect(seconds > 0.3 && seconds < trick.seconds + 0.4)
  }

  /// The roar comes with the dragon's breath, so that one has to last as long as the show.
  @Test func theOthersAreThere() throws {
    #expect(try seconds(.gearUp) > PetGear.seconds(up: true))
    #expect(try seconds(.gearDown) > PetGear.seconds(up: false))
    for sound in [PetSound.smile, .call, .bounce] { #expect(try seconds(sound) > 0.3) }
  }
}
