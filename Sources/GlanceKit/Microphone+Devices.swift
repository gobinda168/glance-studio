import AVFoundation
import CoreAudio
import GlanceCore

extension Microphone {
  /// The ones connected now.
  public static func connected() -> [Microphone] {
    AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.map {
      let link: Link = switch UInt32(bitPattern: $0.transportType) {
      case kAudioDeviceTransportTypeUSB: .usb
      case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
      default: .other
      }
      return Microphone(id: $0.uniqueID, name: $0.localizedName, link: link)
    }
  }

  /// The one dictation, the pet and voice answers listen with.
  public static func inUse(of all: [Microphone] = connected()) -> Microphone? {
    pick(from: all, standard: AVCaptureDevice.default(for: .audio)?.uniqueID, chosen: Prefs.microphone)
  }
}
