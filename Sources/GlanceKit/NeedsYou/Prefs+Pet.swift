import Foundation
import GlanceCore

/// The pet orb (spec 2026-12-23-tasks-board-design.md §4): Settings → Orb Channel, and its own menu.
extension Prefs {
  public static var petShown: Bool {
    get { defaults.object(forKey: "petShown") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "petShown") }
  }

  public static var petName: String {
    get { PetName.clean(defaults.string(forKey: "petName") ?? "") }
    set { defaults.set(PetName.clean(newValue), forKey: "petName") }
  }

  public static var petSize: Double {
    get { PetPlace.size(defaults.object(forKey: "petSize") as? Double ?? PetPlace.defaultSize) }
    set { defaults.set(PetPlace.size(newValue), forKey: "petSize") }
  }

  /// It reads a message aloud when its card comes up.
  public static var petMessages: Bool {
    get { defaults.object(forKey: "petMessages") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "petMessages") }
  }

  public static var petMuted: Bool {
    get { defaults.bool(forKey: "petMuted") }
    set { defaults.set(newValue, forKey: "petMuted") }
  }

  /// Its sound effects (`PetSound`); `petMuted` is about its voice.
  public static var petSounds: Bool {
    get { defaults.object(forKey: "petSounds") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "petSounds") }
  }

  /// Its own of Glance Voice's; until it's picked, the one that reads replies.
  public static var petVoice: VoiceOption {
    get { defaults.string(forKey: "petVoice").map { KokoroVoices.option(id: $0) } ?? kokoroVoice }
    set { defaults.set(newValue.id, forKey: "petVoice") }
  }

  public static let petPitches = 0.9...1.4
  public static var petPitch: Double {
    get { min(max(defaults.object(forKey: "petPitch") as? Double ?? 1.15, petPitches.lowerBound), petPitches.upperBound) }
    set { defaults.set(newValue, forKey: "petPitch") }
  }

  public static var petNature: PetCharacter.Nature {
    get { defaults.string(forKey: "petNature").flatMap(PetCharacter.Nature.init) ?? .cheeky }
    set { defaults.set(newValue.rawValue, forKey: "petNature") }
  }

  public static var petAbout: String {
    get { defaults.string(forKey: "petAbout") ?? "" }
    set { defaults.set(String(newValue.prefix(PetCharacter.aboutLimit)), forKey: "petAbout") }
  }

  /// What it knows about the user (`PetMemory`).
  public static var petMemory: [String] {
    get { defaults.stringArray(forKey: "petMemory") ?? [] }
    set { defaults.set(newValue, forKey: "petMemory") }
  }

  static var petCharacter: PetCharacter {
    PetCharacter(name: petName, nature: petNature, about: petAbout.trimmingCharacters(in: .whitespacesAndNewlines), memory: petMemory)
  }

  /// The upgraded core (`PetCore`), once its model is there.
  static var petCoreOn: Bool {
    get { defaults.bool(forKey: "petCoreOn") }
    set { defaults.set(newValue, forKey: "petCoreOn") }
  }

  /// nil until the user moves it.
  public static var petPlace: PetPlace? {
    get { defaults.data(forKey: "petPlace").flatMap { try? JSONDecoder().decode(PetPlace.self, from: $0) } }
    set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "petPlace") }
  }
}
