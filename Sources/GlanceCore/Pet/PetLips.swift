import CoreGraphics
import Foundation

/// The mouth for a sound.
public enum MouthShape: CaseIterable, Sendable {
  case rest, shut, teeth, small, wide, open, round

  /// Half its width and half its height, on the pet's 120-unit square.
  public var size: CGSize {
    switch self {
    case .rest: CGSize(width: 6, height: 0)
    case .shut: CGSize(width: 5.2, height: 0)
    case .teeth: CGSize(width: 5.4, height: 1.1)
    case .small: CGSize(width: 6, height: 2.2)
    case .wide: CGSize(width: 8.2, height: 3)
    case .open: CGSize(width: 7, height: 6.4)
    case .round: CGSize(width: 3.9, height: 4.4)
    }
  }

  /// The shapes one of Kokoro's sounds goes through; none for a mark that isn't a sound (stress, length, a space).
  static func of(_ sound: String) -> [MouthShape] {
    switch sound {
    case "m", "b", "p": [.shut]
    case "f", "v": [.teeth]
    case "ɑ", "a", "æ", "ʌ", "ɐ", "ɒ": [.open]
    case "i", "ɪ", "e", "ɛ", "ə", "ɚ", "ᵊ", "ᵻ", "j", "A": [.wide]
    case "ɔ", "o", "ʊ", "u", "w", "O", "ɹ", "ɜ", "ʧ", "ʤ", "ʃ", "ʒ", "Q": [.round]
    case "I": [.open, .wide]
    case "W": [.open, .round]
    case "Y": [.round, .wide]
    case "ˈ", "ˌ", "ː", " ": []
    case "", ".", ",", "!", "?", ";", ":", "—", "…", "\"", "(", ")", "“", "”": [.rest]
    default: [.small]
    }
  }
}

/// What the lips do while a line is said: each shape and when it starts, in seconds.
public struct PetLips: Equatable, Sendable {
  public struct Mark: Equatable, Sendable {
    public let at: Double
    public let shape: MouthShape
  }

  public private(set) var marks: [Mark] = []
  public private(set) var end = 0.0
  /// What was cut off the start of the sound.
  public var skipped = 0.0

  /// From Kokoro's sounds and how many frames each lasts. `frame` is one frame in seconds as it is played.
  public init(sounds: [String], frames: [Int], frame: Double) {
    for (sound, count) in zip(sounds, frames) {
      let length = Double(count) * frame, shapes = MouthShape.of(sound)
      for (index, shape) in shapes.enumerated() where marks.last?.shape != shape {
        marks.append(Mark(at: end + length * Double(index) / Double(shapes.count), shape: shape))
      }
      end += length
    }
  }

  /// The mouth at `time`: the shapes around it, averaged, so it glides from one to the next.
  public func mouth(at time: Double) -> CGSize {
    let half = 0.035, from = time + skipped - half, to = time + skipped + half
    var size = CGSize.zero, covered = 0.0
    for (index, mark) in marks.enumerated() {
      let next = index + 1 < marks.count ? marks[index + 1].at : max(end, mark.at)
      let share = min(to, next) - max(from, mark.at)
      guard share > 0 else { continue }
      size.width += mark.shape.size.width * share
      size.height += mark.shape.size.height * share
      covered += share
    }
    let rest = 2 * half - covered
    return CGSize(width: (size.width + MouthShape.rest.size.width * rest) / (2 * half), height: size.height / (2 * half))
  }

  /// The mouth for a voice that has no sounds to go by, from how loud it is (RMS).
  public static func mouth(loudness: Float) -> CGSize {
    let open = min(max(Double(loudness) - 0.01, 0) / 0.14, 1)
    return CGSize(width: 6 + open, height: 6 * open)
  }
}

/// Hears where the user stops talking, from the microphone's loudness, for a chat nobody holds a key in.
public struct SpeechEnd: Sendable {
  public enum Event: Equatable, Sendable { case ended, silence }
  static let quiet = 0.9
  /// The same, once the words so far are a whole sentence.
  static let quietAfterSentence = 0.5
  /// Quiet for this long may be the end: time to make out the words.
  static let pause = 0.25
  static let patience = 8.0

  private var start: TimeInterval?
  private var last: TimeInterval = 0
  private var spoken = 0.0
  private var lastVoice: TimeInterval = 0
  /// The room's own noise: what it hears first, down at once, up slowly, so the gaps between words keep it low.
  private var floor: Float?
  /// The words so far are a whole sentence.
  public var isWhole = false
  /// The user has said something, and is quiet now.
  public var isPausing: Bool { spoken >= 0.15 && last - lastVoice >= Self.pause }

  public init() {}

  public mutating func add(_ level: Float, at time: TimeInterval) -> Event? {
    guard let start else {
      self.start = time
      last = time
      return nil
    }
    let step = min(time - last, 0.2)
    last = time
    // Nothing at all is the microphone still starting; once it has given sound, that is quiet (earbuds send none between words).
    guard level > 0 || floor != nil else { return time - start >= Self.patience ? .silence : nil }
    // Someone who starts at once is not the room.
    let room = floor ?? min(level, 0.02)
    let floor = max(0.001, level < room ? level : room + (level - room) * Float(min(step / 5, 1)))
    self.floor = floor
    if level > max(0.008, floor * 2.5) {
      spoken += step
      lastVoice = time
    }
    if spoken >= 0.15 { return time - lastVoice >= (isWhole ? Self.quietAfterSentence : Self.quiet) ? .ended : nil }
    return time - start >= Self.patience ? .silence : nil
  }
}
