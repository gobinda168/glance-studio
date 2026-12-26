import Foundation

/// The upgraded pet core (an experiment, development builds only): a 135M model on this Mac that makes up the pet's small
/// talk and its little remarks. It is quick and in character, but it knows nothing: real questions never reach it.
public enum PetCoreModel {
  public static let url = URL(string: "https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF/resolve/main/SmolLM2-135M-Instruct-Q8_0.gguf")!
  public static let file = "SmolLM2-135M-Instruct-Q8_0.gguf"
  public static let sha256 = "5a1395716f7913741cc51d98581b9b1228d80987a9f7d3664106742eb06bba83"
  public static let megabytes = 145
}

/// Something that happens to the pet that it can remark on.
public enum PetEvent: CaseIterable, Sendable {
  case tickled, dizzy, called, thrown, quiet

  /// What the model goes on from: a list of these and one more reads better than an order to a model this small.
  var when: String {
    switch self {
    case .tickled: "when tickled"
    case .dizzy: "after spinning around too much"
    case .called: "when its friend calls it over"
    case .thrown: "after being thrown across the screen"
    case .quiet: "when nothing has happened for a while"
    }
  }

  public var lines: [String] {
    switch self {
    case .tickled: ["Hey! That tickles!", "Hehe, stop it, stop it!", "Not the ears! Hahaha!", "Oh no, my belly!"]
    case .dizzy: ["Whoa. Everything is spinning.", "I think I left my tummy over there.", "Who moved the floor?", "Two of you? Lucky me!"]
    case .called: ["Coming, coming!", "Here I am!", "You called?", "Zoom! What are we doing?"]
    case .thrown: ["Wheee! Again!", "I can fly!", "Nice throw!", "Did you see that bounce?"]
    case .quiet: ["Still here. Just thinking about snacks.", "I counted all your windows.", "Psst. Time to stretch?", "It's so quiet, I can hear the pixels."]
    }
  }

  public var face: PetMood {
    switch self {
    case .tickled, .thrown: .laughing
    case .dizzy: .dizzy
    case .called: .done
    case .quiet: .curious
    }
  }
}

/// What the small model is given, and what of its answer the pet may say.
public enum PetCorePrompt {
  public static func remark(_ event: PetEvent, name: String, nature: PetCharacter.Nature) -> String {
    "\(name) is a small, \(nature.rawValue) pet with ears. Short things \(name) says \(event.when):\n"
      + event.lines.map { "- \"\($0)\"\n" }.joined() + "- \""
  }

  private static let chats = [
    ("Hey, how are you?", "I'm great! My ears are extra bouncy today."), ("Good morning", "Good morning! Did you bring snacks?"),
    ("You are so cute", "Hehe, I know! But say it again."), ("I love you", "I love you too! Best human ever."),
    ("What are you doing?", "Watching your cursor. It's very exciting."), ("Thank you", "Any time! That's what I'm here for."),
    ("Good night", "Good night! I'll guard the screen."), ("I'm bored", "Throw me! I dare you."),
  ]

  public static func reply(to words: String, name: String, nature: PetCharacter.Nature) -> String {
    let words = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return "A chat between a friend and \(name), a small, \(nature.rawValue) pet with ears who lives on their screen. \(name) answers in one short, kind, funny sentence.\n"
      + chats.map { "Friend: \($0)\n\(name): \($1)\n" }.joined() + "Friend: \(words)\n\(name):"
  }

  private static let unkind: Set<String> = ["hell", "damn", "god", "kill", "killed", "die", "dead", "death", "hate", "stupid", "fool", "idiot", "ugly", "sex", "sexy",
                                            "drunk", "drugs", "fat", "bathroom", "user", "ai", "email", "emails"]

  /// At most two whole sentences; nil when it stopped halfway, or said something a pet shouldn't.
  public static func clean(_ text: String) -> String? {
    var line = "", sentences = 0
    for character in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") {
      line.append(character)
      if ".!?…".contains(character) { sentences += 1 } else if sentences >= 2, character == " " { break }
    }
    line = line.trimmingCharacters(in: .whitespaces)
    guard let end = line.last, ".!?…".contains(end), (3...110).contains(line.count), !line.contains(where: { "[]{}<>|*#:\"".contains($0) }) else { return nil }
    let words = line.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init)
    return words.isEmpty || words.contains(where: unkind.contains) ? nil : line
  }
}

/// Words that need no answer worth knowing: the small model may take them. Only what is on this list. A question, a request
/// or a worry ("I'm so stressed") goes to Claude, because the small model makes things up and is clumsy with feelings.
public enum PetSmallTalk {
  private static let said: Set<String> = [
    "hi", "hello", "hey", "hi there", "hello there", "hey there", "good morning", "good afternoon", "good evening", "good night", "goodnight",
    "how are you", "how are you doing", "how are you today", "how are you doing today", "how is it going", "hows it going", "how was your day", "how do you feel",
    "whats up", "what is up", "what are you doing", "what are you up to", "are you there", "are you awake", "are you hungry", "are you sleepy", "are you bored",
    "are you happy", "are you okay", "are you ok", "do you like me", "do you love me", "did you miss me", "i love you", "i like you", "i missed you", "i miss you",
    "im bored", "i am bored", "im back", "i am back", "im here", "i am here", "thanks", "thank you", "thank you so much", "well done", "good job", "nice", "wow", "cool",
    "youre cute", "you are cute", "youre so cute", "you are so cute", "youre funny", "you are funny", "youre so funny", "you are so funny", "youre silly", "you are silly",
    "youre the best", "you are the best", "youre awesome", "you are awesome", "good boy", "good girl", "nice to meet you", "nice to see you",
  ]

  public static func isAll(of text: String, name: String) -> Bool {
    let called = plain(name)
    // "Hey Pip, how are you?" is two of them.
    var words = plain(text).filter { !called.contains($0) }
    guard !words.isEmpty else { return !called.isEmpty && !plain(text).isEmpty }
    while !words.isEmpty {
      guard let count = (1...min(words.count, 6)).reversed().first(where: { said.contains(words.prefix($0).joined(separator: " ")) }) else { return false }
      words.removeFirst(count)
    }
    return true
  }

  private static func plain(_ text: String) -> [String] {
    text.lowercased().filter { $0 != "'" && $0 != "’" }.split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }
}
