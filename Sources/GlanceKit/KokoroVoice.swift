import AVFoundation
import FluidAudio
import GlanceCore

/// Kokoro-82M on this Mac, through FluidAudio's Core ML pipeline (shown as "Glance Voice"). It loads on first use and
/// is freed after a few idle minutes, then loads again on the next request. One shared instance serves narration and
/// Settings previews, so the model is in memory at most once.
@MainActor
final class KokoroVoice {
  static let shared = KokoroVoice()

  /// Why Kokoro couldn't load. Set by the first failed load; later requests fail straight away with it.
  private(set) var loadFailure: String?
  private var manager: KokoroAneManager?
  private var loading: Task<KokoroAneManager, Error>?
  private lazy var idle = IdleRelease(after: .seconds(180)) { [weak self] in await self?.unload() }

  /// Loads the model now (Settings and `voice-check` time it). Narration loads on its first paragraph.
  func prepare() async throws {
    idle.begin()
    defer { idle.end() }
    _ = try await loaded()
  }

  /// Kept loaded until let go of, however long nobody speaks.
  func hold(_ on: Bool) {
    guard on else { return idle.end() }
    idle.begin()
    // The first words after loading take most of a second: these are for nobody.
    Task { _ = try? await wav(for: "Hello.", voice: KokoroVoices.defaultVoice.id) }
  }

  /// What will be said soon, being made while something else is still said.
  private var ahead: [String: Task<KokoroAneSynthesisResult, Error>] = [:]

  func ready(_ text: String, voice: String) {
    guard ahead[voice + text] == nil else { return }
    ahead[voice + text] = Task { try await self.make(text, voice: voice) }
  }

  /// It won't be said after all.
  func forget() {
    ahead.values.forEach { $0.cancel() }
    ahead.removeAll()
  }

  private func make(_ text: String, voice: String) async throws -> KokoroAneSynthesisResult {
    idle.begin()
    defer { idle.end() }
    return try await loaded().synthesizeDetailed(text: text, voice: voice)
  }

  /// One paragraph as playable 24 kHz buffers, and what the lips do meanwhile. Long text is chunked inside FluidAudio.
  /// `tight`: without most of the quiet around it (a third of a second before, half a second after).
  func audio(for text: String, voice: String, tight: Bool = false) async throws -> (buffers: [AVAudioPCMBuffer], lips: PetLips?) {
    let result = if let made = ahead.removeValue(forKey: voice + text) { try await made.value } else { try await make(text, voice: voice) }
    let rate = Double(result.sampleRate), heard = tight ? Self.heard(result.samples, rate: rate) : result.samples.indices
    var lips = Self.lips(result)
    lips?.skipped = Double(heard.lowerBound) / rate
    return (AudioBuffers.make(floats: Array(result.samples[heard]), sampleRate: rate), lips)
  }

  /// The part with a voice in it, and a little around that: a word can start softly, and a sentence needs a breath after it.
  nonisolated static func heard(_ samples: [Float], rate: Double) -> Range<Int> {
    guard let first = samples.firstIndex(where: { abs($0) > 0.01 }), let last = samples.lastIndex(where: { abs($0) > 0.01 }) else { return samples.indices }
    return max(0, first - Int(rate * 0.06))..<min(samples.count, last + Int(rate * 0.2))
  }

  /// Nil when the sounds' lengths don't add up to the audio: the loudness moves the mouth then.
  private static func lips(_ result: KokoroAneSynthesisResult) -> PetLips? {
    let frames = result.predictedDurations.map(Int.init)
    guard !sounds.isEmpty, result.acousticFrames > 0, frames.count == result.inputIds.count,
          frames.reduce(0, +) == result.acousticFrames else { return nil }
    return PetLips(sounds: result.inputIds.map { sounds[$0] ?? "" }, frames: frames,
                   frame: result.durationSeconds / Double(result.acousticFrames))
  }

  /// Kokoro's sounds by their number, from the model's own list. Read once it has loaded, so the file is there.
  private static let sounds: [Int32: String] = {
    guard let cache = try? TtsCacheDirectory.ensure(),
          let data = try? Data(contentsOf: cache.appendingPathComponent("Models/kokoro-82m-coreml/ANE/vocab.json")),
          let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    let numbers = (file["vocab"] as? [String: Any] ?? file).compactMapValues { ($0 as? NSNumber)?.int32Value }
    return Dictionary(numbers.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
  }()

  /// A short preview as a WAV file's bytes.
  func wav(for text: String, voice: String) async throws -> Data {
    idle.begin()
    defer { idle.end() }
    return try await loaded().synthesize(text: text, voice: voice)
  }

  /// Drops the models and voice packs. The next request loads them again.
  private func unload() async {
    guard let manager else { return }
    self.manager = nil
    loading = nil
    await manager.cleanup()
  }

  private func loaded() async throws -> KokoroAneManager {
    if let manager { return manager }
    if let loadFailure { throw TTSFailure.unavailable(loadFailure) }
    let task = loading ?? Task { try await Self.load() }
    loading = task
    do {
      let manager = try await task.value
      self.manager = manager
      return manager
    } catch {
      loading = nil
      let reason = "Glance Voice unavailable: \(error.localizedDescription)"
      loadFailure = reason
      throw TTSFailure.unavailable(reason)
    }
  }

  /// Copies the bundled model into FluidAudio's cache where it's missing, then loads from the cache. With every file
  /// present FluidAudio downloads nothing.
  nonisolated private static func load() async throws -> KokoroAneManager {
    let bundled = (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Kokoro")
    try KokoroSeed.seed(bundle: bundled, cache: try TtsCacheDirectory.ensure().appendingPathComponent("Models"))
    let manager = KokoroAneManager()
    try await manager.initialize()
    return manager
  }
}
