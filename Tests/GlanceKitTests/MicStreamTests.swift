import Foundation
import Testing
@testable import GlanceKit

/// No microphone is opened: the stand-in hands out sound and stops by itself, as one does when it's unplugged.
@MainActor
struct MicStreamTests {
  final class Fake: @unchecked Sendable {
    var opens = 0, closes = 0, failures = 0
    var sound: (@Sendable (Data, Float) -> Void)?
    var lose: (@Sendable () -> Void)?
  }

  let fake = Fake()

  func make() -> MicStream {
    let fake = fake
    return MicStream { onSound, onLost in
      fake.opens += 1
      if fake.failures > 0 {
        fake.failures -= 1
        throw MicStream.Failure.noInput
      }
      (fake.sound, fake.lose) = (onSound, onLost)
      return { fake.closes += 1 }
    }
  }

  /// Everything the fake said has arrived: it goes through the main queue, in order.
  func settle() async { await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } } }

  /// The suite can be busy: up to 10 s for what takes 0.2.
  func opened(_ times: Int) async {
    for _ in 0..<500 where fake.opens < times { try? await Task.sleep(for: .milliseconds(20)) }
  }

  @Test func aMicrophoneThatStopsIsOpenedAgainAndNothingHeardIsLost() async throws {
    let mic = make()
    try mic.start()
    fake.sound?(Data([1, 1]), 0.1)
    fake.lose?()
    await settle()
    #expect(fake.opens == 2 && fake.closes == 1)
    fake.sound?(Data([2, 2]), 0.2)
    await settle()
    #expect(mic.level.value == 0.2)
    #expect(mic.stop() == Data([1, 1, 2, 2]))
    #expect(fake.closes == 2)
  }

  @Test func itTriesAgainWhenTheMicrophoneIsNotReadyYet() async throws {
    let mic = make()
    try mic.start()
    fake.sound?(Data([1, 1]), 0.1)
    fake.failures = 1
    fake.lose?()
    await opened(3)
    #expect(fake.opens == 3)
    fake.sound?(Data([2, 2]), 0.2)
    await settle()
    #expect(mic.stop() == Data([1, 1, 2, 2]))
  }

  @Test func afterStopItStaysClosed() async throws {
    let mic = make()
    try mic.start()
    fake.lose?()
    _ = mic.stop()
    await settle()
    #expect(fake.opens == 1 && fake.closes == 1)
    #expect(mic.level.value == 0)
  }

  @Test func oneThatKeepsStoppingIsLeftAlone() async throws {
    let mic = make()
    try mic.start()
    for _ in 0..<20 {
      fake.lose?()
      await settle()
    }
    #expect(fake.opens == 6)
    mic.stop()
  }
}
