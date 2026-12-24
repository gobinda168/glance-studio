import Foundation
import Testing
@testable import GlanceCore
@testable import GlanceKit

/// Everything outside is a stand-in: no microphone, no voice, no Claude.
@MainActor
struct PetTalkTests {
  final class Fake {
    var listens = 0, cancels = 0, releases = 0, hushes = 0
    var asked: [String] = [], said: [String] = [], tricks: [PetTrick] = []
    var level: Float = 0.003, working = false, silence: String?
    /// What the voice waits for, when a test wants it to be still talking.
    var talking: CheckedContinuation<Bool, Never>?
    var holds = false
  }

  let fake = Fake()

  func make() -> PetTalk {
    let fake = fake
    var outside = PetTalk.Outside(
      listen: { _ in fake.listens += 1 }, release: { fake.releases += 1 }, cancel: { fake.cancels += 1 }, loudness: { fake.level },
      trick: { fake.tricks.append($0); return true }, halt: {})
    outside.ask = { text in
      guard !fake.working else { return false }
      fake.asked.append(text)
      fake.working = true
      return true
    }
    outside.isWorking = { fake.working }
    outside.say = { text in
      fake.said.append(text)
      guard fake.holds else { return true }
      return await withCheckedContinuation { fake.talking = $0 }
    }
    outside.hush = {
      fake.hushes += 1
      fake.talking?.resume(returning: false)
      fake.talking = nil
    }
    outside.silence = { fake.silence }
    outside.warm = {}
    return PetTalk(outside)
  }

  /// The user says this, as a hold or as a turn of a chat.
  func say(_ text: String, to pet: PetTalk) {
    pet.began()
    pet.transcribing()
    pet.finished(text)
    if fake.asked.last == text, fake.working { pet.asked() }
  }

  func answer(_ text: String, detail: String? = nil, to pet: PetTalk) {
    fake.working = false
    pet.answered(text, detail: detail)
  }

  func pause(_ seconds: Double = 0.03) async { try? await Task.sleep(for: .seconds(seconds)) }

  /// Waits for it, up to 10 s: the suite can be busy.
  func until(_ happened: () -> Bool) async {
    for _ in 0..<500 where !happened() { await pause(0.02) }
  }

  @Test func aHoldIsAnsweredByThePetItself() async {
    let pet = make()
    say("How are you?", to: pet)
    #expect(fake.asked == ["How are you?"] && pet.state == .thinking && pet.caption == .init(text: "How are you?", isUser: true))
    answer("[happy] I'm great! [wave] Bye.", detail: "| a | b |", to: pet)
    #expect(pet.state == .answering && pet.caption == .init(text: "I'm great! Bye.", more: "| a | b |"))
    await pause()
    #expect(fake.said == ["I'm great!", "Bye."] && fake.tricks == [.wave])
    #expect(pet.state == .quiet && pet.face == nil && fake.listens == 0)
  }

  @Test func aChatListensAgainUntilBye() async {
    let pet = make()
    pet.toggle()
    #expect(pet.isChatting && pet.state == .opening && fake.listens == 1)
    say("What's next?", to: pet)
    answer("Stand-up.", to: pet)
    await pause()
    #expect(pet.state == .opening && fake.listens == 2)
    say("Bye!", to: pet)
    await pause()
    #expect(!pet.isChatting && pet.state == .quiet && fake.listens == 2 && fake.asked.count == 1 && fake.tricks == [.wave])
  }

  @Test func tricksNeedNoClaude() async {
    let pet = make()
    say("Do a backflip", to: pet)
    await pause()
    #expect(fake.asked.isEmpty && fake.tricks == [.flip] && fake.said == ["Ooh, watch this!", "Ta-da!"] && pet.state == .quiet)
  }

  @Test func aTapOnlyStopsTheTalking() async {
    let pet = make()
    pet.start()
    fake.holds = true
    say("Tell me a story", to: pet)
    answer("Once upon a time. [flip] The end.", to: pet)
    await pause()
    #expect(pet.state == .answering && pet.tapped())
    await pause()
    // Nothing left of the story goes on, and it listens.
    #expect(fake.said == ["Once upon a time."] && fake.tricks.isEmpty && pet.state == .opening && pet.isChatting)
    #expect(pet.tapped() && !pet.isChatting && pet.state == .quiet && fake.cancels == 1)
    #expect(!pet.tapped())
  }

  @Test func anEndedChatSaysNothingLater() async {
    let pet = make()
    pet.start()
    say("Long question", to: pet)
    pet.end()
    answer("Late answer.", to: pet)
    await pause()
    #expect(fake.said.isEmpty && pet.caption == nil && pet.state == .quiet)
  }

  @Test func dictatingElsewhereKeepsTheAnswer() async {
    let pet = make()
    say("What's next?", to: pet)
    pet.makeWay()
    #expect(pet.state == .thinking)
    answer("Stand-up.", to: pet)
    await pause()
    #expect(fake.said == ["Stand-up."])
    // While it talks, the hold stops it.
    fake.holds = true
    pet.play([.say("One.", nil), .say("Two.", nil)])
    await pause()
    pet.makeWay()
    await pause()
    #expect(fake.said.last == "One." && pet.state == .quiet)
  }

  @Test func aSecondQuestionWaitsForTheFirst() async {
    let pet = make()
    say("One?", to: pet)
    say("Two?", to: pet)
    await pause()
    #expect(fake.asked == ["One?"] && fake.said == [PetTalk.busy] && pet.state == .thinking)
    answer("First.", to: pet)
    await pause()
    #expect(fake.said.last == "First." && pet.state == .quiet)
  }

  @Test func everyWayAnAnswerFailsEndsTheThinking() async {
    let pet = make()
    pet.start()
    say("One?", to: pet)
    fake.working = false
    pet.gaveUp()
    #expect(!pet.isChatting && pet.state == .quiet)
    // An empty answer is an answer.
    pet.start()
    say("Two?", to: pet)
    answer("", to: pet)
    await pause()
    #expect(pet.isChatting && pet.state == .opening && pet.caption == nil)
  }

  @Test func itOnlyLooksLikeListeningOnceThereIsSound() async {
    for inChat in [true, false] {
      let pet = make()
      fake.level = 0
      if inChat { pet.start() }
      pet.began()
      await pause(0.12)
      #expect(pet.state == .opening)
      fake.level = 0.003
      await until { pet.state == .listening }
      #expect(pet.state == .listening)
      pet.end()
    }
  }

  @Test func aNoisyRoomClosesTheMicrophone() {
    let pet = make()
    pet.start()
    pet.failed(DictationController.nothingHeard)
    #expect(pet.isChatting && fake.listens == 2)
    pet.failed(DictationController.nothingHeard)
    #expect(!pet.isChatting && fake.listens == 2 && pet.state == .quiet)
    // No permission, no model: said once, and no second try.
    pet.start()
    pet.failed("Allow the microphone")
    #expect(!pet.isChatting && fake.listens == 3 && pet.caption?.text == "Allow the microphone")
  }

  @Test func itHearsTheEndOfTheUsersWords() async {
    let pet = make()
    pet.start()
    pet.began()
    fake.level = 0.1
    await pause(0.5)
    fake.level = 0.003
    await until { fake.releases + fake.cancels > 0 }
    #expect(fake.releases == 1 && fake.cancels == 0)
  }

  @Test func inAMeetingItShowsAndDoesNotTalk() async {
    let pet = make()
    fake.silence = "The user is in a meeting."
    pet.start()
    #expect(!pet.isChatting && fake.listens == 0 && pet.caption != nil)
    say("What's next?", to: pet)
    answer("Stand-up.", to: pet)
    await pause()
    #expect(fake.said.isEmpty && pet.caption?.text == "Stand-up." && pet.state == .quiet)
  }
}
