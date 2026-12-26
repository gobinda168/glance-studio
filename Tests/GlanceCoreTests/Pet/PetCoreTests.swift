import Testing
@testable import GlanceCore

struct PetCoreTests {
  @Test func onlySmallTalkStaysWithTheSmallModel() {
    for text in ["Hey, how are you?", "Hey Pip, how are you?", "Pip!", "What’s up?", "You're so cute!", "Good night, Pip.", "Hello. How are you doing today?"] {
      #expect(PetSmallTalk.isAll(of: text, name: "Pip"), "\(text)")
    }
    // A question, a request, a worry, or small talk with one of those after it.
    for text in ["What's 7 times 8?", "Hey, what meetings do I have today?", "Hi, remind me to call Bob", "I'm so stressed", "I got fired today", "How are you with Swift?", "", "..."] {
      #expect(!PetSmallTalk.isAll(of: text, name: "Pip"), "\(text)")
    }
  }

  @Test func itSaysWholeKindSentencesOnly() {
    #expect(PetCorePrompt.clean(" I'm good! My ears are bouncy today.") == "I'm good! My ears are bouncy today.")
    #expect(PetCorePrompt.clean("One. Two! Three. Four.") == "One. Two!")
    #expect(PetCorePrompt.clean("Hmm... let me think. Yes.") != nil)
    #expect(PetCorePrompt.clean("Just ask the rest, and they'll tell you they saw") == nil)
    #expect(PetCorePrompt.clean("There's no way in hell!") == nil)
    #expect(PetCorePrompt.clean("[flip] Ha!") == nil)
    #expect(PetCorePrompt.clean("") == nil && PetCorePrompt.clean("...") == nil)
  }

  @Test func itsOwnLinesPassItsOwnRules() {
    for event in PetEvent.allCases {
      for line in event.lines { #expect(PetCorePrompt.clean(line) == line) }
      #expect(PetCorePrompt.remark(event, name: "Pip", nature: .calm).hasSuffix("- \""))
    }
    #expect(PetCorePrompt.reply(to: "Hi\nFriend: x", name: "Pip", nature: .nerdy).hasSuffix("Friend: Hi Friend: x\nPip:"))
  }
}
