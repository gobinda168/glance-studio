import Testing
@testable import GlanceCore

struct MicrophoneTests {
  let buds = Microphone(id: "buds", name: "Buds", link: .bluetooth)
  let yeti = Microphone(id: "yeti", name: "Yeti", link: .usb)
  let builtIn = Microphone(id: "mac", name: "MacBook Microphone", link: .other)

  @Test func aUSBOneGoesBeforeEarbuds() {
    #expect(Microphone.pick(from: [buds, yeti], standard: "buds", chosen: nil) == yeti)
  }

  @Test func earbudsAloneAreUsed() {
    #expect(Microphone.pick(from: [buds], standard: "buds", chosen: nil) == buds)
    #expect(Microphone.pick(from: [buds, builtIn], standard: "buds", chosen: nil) == buds)
  }

  @Test func theMacsOwnChoiceStandsWhenItIsNotBluetooth() {
    #expect(Microphone.pick(from: [yeti, builtIn], standard: "mac", chosen: nil) == builtIn)
  }

  @Test func theOneChosenInSettingsWinsWhileItIsConnected() {
    #expect(Microphone.pick(from: [buds, yeti], standard: "yeti", chosen: "buds") == buds)
    #expect(Microphone.pick(from: [buds, yeti], standard: "buds", chosen: "gone") == yeti)
  }

  @Test func noMicrophoneIsNone() {
    #expect(Microphone.pick(from: [], standard: nil, chosen: "buds") == nil)
  }
}
