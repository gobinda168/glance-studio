import AVFoundation
import Combine
import Foundation
import GlanceCore

/// Plays the sound files a reply names, one at a time, and keeps the videos beside them to that rule: whatever starts stops
/// the others and the voices. Files on this Mac only.
@MainActor
public final class SoundPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
  public static let shared = SoundPlayer()

  /// The file in the player, playing or paused.
  @Published public private(set) var path: String?
  @Published public private(set) var isPlaying = false

  private var player: AVAudioPlayer?
  /// Where the files that were left stand.
  private var places: [String: Double] = [:]
  private weak var video: AVPlayer?

  public func toggle(_ file: String) {
    if path == file, isPlaying { pause() } else { play(file) }
  }

  /// Where a file stands, in seconds.
  public func time(_ file: String) -> Double { (path == file ? player?.currentTime : places[file]) ?? 0 }

  /// Goes to a place in the file and plays from there.
  public func seek(_ file: String, to seconds: Double) {
    guard load(file), let player else { return }
    player.currentTime = min(max(0, seconds), max(0, player.duration - 0.1))
    objectWillChange.send()
    if !isPlaying { play(file) }
  }

  public func pause() {
    player?.pause()
    if isPlaying { isPlaying = false }
    video?.pause()
  }

  /// A video starts: everything else stops.
  public func started(_ player: AVPlayer) {
    if video !== player { video?.pause() }
    video = nil
    SessionVoices.silenceOthers?()
    SessionVoices.stopAll()
    video = player
  }

  private func play(_ file: String) {
    guard load(file) else { return }
    SessionVoices.silenceOthers?()
    SessionVoices.stopAll()
    isPlaying = player?.play() == true
  }

  private func load(_ file: String) -> Bool {
    if path == file, player != nil { return true }
    guard let next = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: file)) else { return false }
    pause()
    if let path, let player { places[path] = player.currentTime }
    next.delegate = self
    next.currentTime = places[file] ?? 0
    player = next
    path = file
    return true
  }

  public nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
    let id = ObjectIdentifier(finished)
    Task { @MainActor in
      guard let player, ObjectIdentifier(player) == id else { return }
      player.currentTime = 0
      isPlaying = false
    }
  }
}

/// A sound's length and its shape as bars, 0 to 1.
public struct SoundFacts: Equatable, Sendable {
  public var seconds: Double
  public var peaks: [Float]

  private final class Entry { let facts: SoundFacts; init(_ facts: SoundFacts) { self.facts = facts } }
  nonisolated(unsafe) private static let known = NSCache<NSString, Entry>()

  /// Nil when the file can't be played.
  public static func read(_ path: String) async -> SoundFacts? {
    let changed = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    let key = "\(path) \(changed?.timeIntervalSince1970 ?? 0)" as NSString
    if let entry = known.object(forKey: key) { return entry.facts }
    let facts = await MediaGate.shared.run { measure(URL(fileURLWithPath: path)) }
    if let facts { known.setObject(Entry(facts), forKey: key) }
    return facts
  }

  static func measure(_ url: URL, bars: Int = 120) -> SoundFacts? {
    guard let file = try? AVAudioFile(forReading: url), file.length > 0, file.processingFormat.sampleRate > 0 else { return nil }
    let each = file.length / Int64(bars)
    // An hour of sound is not read whole: a stretch of each bar says how loud it is.
    let size = AVAudioFrameCount(min(max(each, 1), 16_384))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: size) else { return nil }
    var loud: [Float] = []
    for bar in 0..<bars {
      file.framePosition = min(Int64(bar) * each, file.length - 1)
      buffer.frameLength = 0
      guard (try? file.read(into: buffer, frameCount: size)) != nil, let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { loud.append(0); continue }
      var sum: Float = 0
      for frame in 0..<Int(buffer.frameLength) { sum += samples[frame] * samples[frame] }
      loud.append((sum / Float(buffer.frameLength)).squareRoot())
    }
    let top = max(loud.max() ?? 0, .leastNormalMagnitude)
    return SoundFacts(seconds: Double(file.length) / file.processingFormat.sampleRate, peaks: loud.map { $0 / top })
  }
}

/// The shape a video is drawn in, known before the page draws it: a tile that changed shape would move the words under it.
public enum VideoShape {
  nonisolated(unsafe) private static let known = NSCache<NSString, NSNumber>()

  /// Width by height, 16:9 when the file doesn't say in time.
  /// shortcut: holds the caller up to 0.15 s the first time a file shows; read it while the reply is still written if that is ever felt.
  public static func of(_ path: String) -> CGFloat {
    if let shape = known.object(forKey: path as NSString) { return CGFloat(shape.doubleValue) }
    final class Box: @unchecked Sendable { var shape: Double? }
    let box = Box(), done = DispatchSemaphore(value: 0)
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    asset.loadTracks(withMediaType: .video) { tracks, _ in
      guard let track = tracks?.first else { done.signal(); return }
      track.loadValuesAsynchronously(forKeys: ["naturalSize", "preferredTransform"]) {
        let size = track.naturalSize.applying(track.preferredTransform)
        if size.width != 0, size.height != 0 { box.shape = Double(abs(size.width / size.height)) }
        done.signal()
      }
    }
    // Kept as it was first drawn, a late answer too: the page must not move.
    let shape = done.wait(timeout: .now() + 0.15) == .success ? box.shape ?? 16.0 / 9 : 16.0 / 9
    known.setObject(NSNumber(value: shape), forKey: path as NSString)
    return CGFloat(shape)
  }
}
