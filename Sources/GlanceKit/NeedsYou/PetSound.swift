import AppKit
import AVFoundation
import GlanceCore

/// What the pet sounds like: Web/pet-sounds, made on its animations' own timing by design-system/glance/pet-sounds/make.py.
public struct PetSound: Sendable {
  private let name: String

  public static let smile = PetSound(name: "smile")
  public static let gearUp = PetSound(name: "gearUp"), gearDown = PetSound(name: "gearDown")
  public static let call = PetSound(name: "call"), bounce = PetSound(name: "bounce")
  public static func trick(_ trick: PetTrick) -> PetSound { PetSound(name: trick.rawValue) }

  var url: URL { Resources.web.appendingPathComponent("pet-sounds/\(name).m4a") }

  @MainActor private static var player: AVAudioPlayer?

  /// Over the one before. Not into a meeting or a microphone, not over Glance's voice, and not without the movement.
  @MainActor public func play(from seconds: Double = 0) {
    Self.stop()
    guard Prefs.petSounds, SpeechQueue.quietReason() == nil, !MeetingRecorder.shared.isRecording, !MicStream.isOpen,
          !SpeechQueue.shared.isSpeaking, !SpeechQueue.shared.otherSpeech(),
          !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    Self.player = try? AVAudioPlayer(contentsOf: url)
    Self.player?.volume = 0.7
    Self.player?.currentTime = max(seconds, 0)
    Self.player?.play()
  }

  @MainActor public static func stop() {
    player?.stop()
    player = nil
  }
}
