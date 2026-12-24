import Foundation
import GlanceCore
import Testing
@testable import GlanceKit

/// Under another panel throughout, so no window or key of theirs is ever up.
@MainActor @Suite(.serialized) struct NoticeCardsTests {
  private let cards = NoticeCards.shared
  init() { NoticeCards.shared.isCovered = { true } }

  private func prompt(_ question: String, call: String = "c") -> PendingPrompt {
    PendingPrompt(surface: "S", cwd: "/x/acme", call: ToolCall(id: call, name: "AskUserQuestion", input: .object([:])),
                  screen: DialogScreen(question: question, detail: [], options: [], selected: 0, submitAfter: nil), created: Date())
  }

  @Test func aNewPromptWaitsAndItsNextQuestionStaysWhereItWas() {
    NeedsYouCards.update([prompt("Which?")])
    #expect(cards.isAway("prompt:S") && cards.id == nil && OrbAttention.cards == "waiting")
    NeedsYouCards.update([prompt("And where?")])
    #expect(cards.isAway("prompt:S"))
    cards.show("prompt:S", CardFace(mark: .glance, who: "acme", status: .asks)) { _, _ in }
    #expect(cards.id == "prompt:S")
    NeedsYouCards.update([prompt("Since when?")])
    #expect(cards.id == "prompt:S" && cards.face?.title == "Since when?")
    // Another dialog altogether.
    NeedsYouCards.update([prompt("Which?", call: "d")])
    #expect(cards.isAway("prompt:S"))
    NeedsYouCards.update([])
    #expect(!cards.isShown("prompt:S") && OrbAttention.cards == nil)
  }

  @Test func aMeetingIsAheadAndTheOrbsSayWhatIsShown() {
    func show(_ id: String, _ level: CardQueue.Level) {
      var face = CardFace(mark: .glance, who: id, status: .asks)
      face.level = level
      cards.show(id, face) { _, _ in }
    }
    show("prompt:A", .asks)
    show("meeting:1", .now)
    #expect(cards.id == "meeting:1" && cards.more == 1 && cards.next == "prompt:A" && OrbAttention.cards == "meeting")
    cards.putAway("meeting:1")
    #expect(cards.id == "prompt:A" && OrbAttention.cards == "waiting")
    cards.drop("prompt:A")
    #expect(cards.id == nil && OrbAttention.cards == "meeting")
    // Out of sight they can't be opened, or brought back.
    #expect(!cards.tap() && cards.isAway("meeting:1"))
    cards.drop("meeting:1")
    #expect(OrbAttention.cards == nil)
  }

  @Test func wordsTypedKeepTheirCardAndComeBackWithIt() {
    let face = CardFace(mark: .glance, who: "Sam", status: .age(Date()))
    cards.show("a", face) { _, _ in }
    cards.draft = "On it"
    var urgent = face
    urgent.level = .now
    cards.show("b", urgent) { _, _ in }
    #expect(cards.id == "a" && cards.draft == "On it")
    cards.showNext()
    #expect(cards.id == "b" && cards.draft.isEmpty)
    cards.drop("b")
    #expect(cards.id == "a" && cards.draft == "On it")
    cards.drop("a")
  }
}
