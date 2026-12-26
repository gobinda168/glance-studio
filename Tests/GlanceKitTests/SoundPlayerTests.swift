import AVFoundation
import Foundation
import Testing
@testable import GlanceKit

@Suite struct SoundPlayerTests {
  /// One second of quiet, one of loud.
  @Test func aSoundsLengthAndShapeAreRead() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
    buffer.frameLength = 16_000
    for frame in 0..<16_000 { buffer.floatChannelData![0][frame] = sin(Float(frame) * 0.5) * (frame < 8000 ? 0.1 : 0.8) }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    let facts = try #require(SoundFacts.measure(url))
    #expect(facts.seconds == 2 && facts.peaks.count == 120 && facts.peaks.max() == 1)
    #expect(facts.peaks[30] < 0.2 && facts.peaks[90] > 0.9)
    #expect(SoundFacts.measure(URL(fileURLWithPath: #filePath)) == nil)
  }

  @MainActor @Test func listenReadsAFilesNameAndSentenceNotItsPath() {
    let said = ReplyVoice.segments("Done.\n\n```flow\nA → B\n```\n\n- **Film:** `/a/b/film.mp4` Two minutes.")
    #expect(said.map { "\($0.block) \($0.text)" } == ["0 Done.", "2 Film: Two minutes."])
  }
}
