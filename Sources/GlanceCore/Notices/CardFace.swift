import Foundation

/// What the one notification card shows, whatever it's about (the replica's `cards.js`): who, which session, the words, what
/// they're about, the answers. Every source turns into one of these; `NoticeCardView` draws it.
public struct CardFace: Equatable, Sendable {
  public enum Mark: Equatable, Sendable {
    case icon(StudioIcons.Name)
    /// Their picture, with the source's icon on its corner.
    case person(Notice)
    /// Glance itself.
    case glance
  }

  public enum Status: Equatable, Sendable {
    case age(Date), starts(Date), asks, failed
  }

  public enum Key: Equatable, Sendable {
    case choice(Int), allow, deny, open, reply

    public var hint: String {
      switch self {
      case .choice(let index): "⌥\(index + 1)"
      case .allow: "⌥Y"
      case .deny: "⌥N"
      case .open: "⌥O"
      case .reply: "⌥R"
      }
    }
  }

  public struct Answer: Equatable, Sendable {
    public var title: String
    public var key: Key?
    /// One of several to tick; nil for a plain answer.
    public var ticked: Bool?
    public var isOff: Bool

    public init(_ title: String, key: Key? = nil, ticked: Bool? = nil, isOff: Bool = false) {
      (self.title, self.key, self.ticked, self.isOff) = (title, key, ticked, isOff)
    }
  }

  public struct Open: Equatable, Sendable {
    public var title: String
    public var icon: StudioIcons.Name

    public init(_ title: String, _ icon: StudioIcons.Name) { (self.title, self.icon) = (title, icon) }
    public static let terminal = Open("Open terminal", .terminal)
  }

  public struct Edit: Equatable, Sendable {
    public var path: String
    public var added: Int
    public var removed: Int
  }

  /// A ticket in a list, with its action beside it.
  public struct Row: Equatable, Identifiable, Sendable {
    public enum Act: Equatable, Sendable { case button(String), choose([Notice.Action]), moving, done(String) }
    public let id: String
    public var key: String
    public var title: String
    public var detail: String
    public var act: Act

    public init(id: String, key: String, title: String, detail: String, act: Act) {
      (self.id, self.key, self.title, self.detail, self.act) = (id, key, title, detail, act)
    }
  }

  public var level = CardQueue.Level.rest
  /// Someone waits for the answer, so it doesn't leave by itself.
  public var waits = false
  public var mark: Mark
  public var who: String
  public var session: String?
  public var status: Status
  public var title: String?
  /// Their own words.
  public var said: String?
  public var body: String?
  public var code: String?
  public var edit: Edit?
  public var plan: String?
  public var rows: [Row] = []
  public var answers: [Answer] = []
  /// Answers under each other though they'd fit side by side: a dialog's own options.
  public var stacks = false
  /// The first answer is the one to expect.
  public var hasMain = true
  /// Several can be ticked, then sent with Submit.
  public var submits = false
  /// The text field's hint; nil without one.
  public var field: String?
  public var open: Open?
  /// Behind "…", in the place of Open.
  public var menu: [Notice.Action] = []
  public var replies = false
  public var explains = false
  public var note: String?
  public var work: String?
  public var problem: String?
  /// The meeting's light.
  public var glows = false
  /// ✕ only puts it off: behind the pet, or a message in the pet's menu.
  public var isLater = false
  /// fn held with the pointer on it answers it.
  public var hears = false
  /// fn held anywhere does: only the card can answer it.
  public var hearsAnywhere = false

  public init(mark: Mark, who: String, status: Status) { (self.mark, self.who, self.status) = (mark, who, status) }

  // MARK: Layout

  /// Full-width rows: a dialog's own options, more than three, or long ones.
  public var listsAnswers: Bool {
    stacks || answers.count > 3 || answers.contains { $0.title.count > 22 || $0.ticked != nil }
  }
  /// The coral one: none is the obvious choice among ticks, or for a plan.
  public var mainAnswer: Int? { answers.isEmpty || !hasMain || plan != nil || answers.contains { $0.ticked != nil } ? nil : 0 }
  /// Open is all it can do, so it's the main action.
  public var onlyOpens: Bool {
    open != nil && answers.isEmpty && !replies && !submits && field == nil && rows.isEmpty && menu.isEmpty
  }
  /// One short action, beside the words.
  public var isInline: Bool {
    let one = onlyOpens || (answers.count == 1 && !listsAnswers && open == nil && menu.isEmpty && !replies && !submits)
    return one && field == nil && code == nil && edit == nil && plan == nil && rows.isEmpty
  }

  /// The keys on it, and only those, work while it shows.
  public var keys: [Key] {
    answers.compactMap(\.key) + (replies ? [.reply] : []) + (open != nil && menu.isEmpty ? [.open] : [])
  }

  static func numbered(_ titles: [String]) -> [Answer] {
    titles.enumerated().map { Answer($1, key: $0 < 4 ? .choice($0) : nil) }
  }

  public static func icon(_ source: Notice.Source) -> StudioIcons.Name {
    switch source {
    case .slack: .chats
    case .github: .pullRequest
    case .meeting: .clock
    case .claude: .terminal
    case .tickets: .checklist
    case .automations: .automations
    }
  }
}

// MARK: - From a notice

extension CardFace {
  /// `session`: the name of the Claude session it came from. `canReply`: an answer can go back.
  public static func of(_ notice: Notice, session: String? = nil, canReply: Bool = false) -> CardFace {
    var face = CardFace(mark: .icon(icon(notice.source)), who: notice.title, status: .age(notice.date))
    face.answers = numbered((notice.actions ?? []).map(\.title))
    switch notice.source {
    case .slack: face.slack(notice)
    case .github: face.github(notice)
    case .claude: face.claude(notice, session: session)
    case .tickets: face.ticket(notice)
    case .automations: face.automation(notice)
    case .meeting:
      face.session = notice.place
      face.title = notice.preview
    }
    if canReply, face.answers.isEmpty {
      face.replies = true
      face.explains = PetMessage.takes(notice)
      face.isLater = face.explains
    }
    return face
  }

  private mutating func slack(_ notice: Notice) {
    level = .wrote
    if !notice.people.isEmpty || notice.avatarURL != nil { mark = .person(notice) }
    session = notice.place == "DM" ? "Direct message" : notice.place == who ? nil : notice.place
    said = notice.preview
    if case .slack = notice.target { open = Open("Open in Slack", .chats) }
  }

  private mutating func github(_ notice: Notice) {
    let subject = notice.meta["subject"] ?? notice.title, place = notice.place ?? notice.title
    switch notice.target {
    case .pullRequest: open = Open("Open pull request", .pullRequest)
    case .issue: open = Open("Open issue", .pullRequest)
    default: break
    }
    who = place
    title = subject
    switch notice.kind {
    // GitHub names whoever wrote last there, who needn't be the one who asked.
    case .githubReviewRequested: (level, title, said) = (.wrote, "Your review is asked for", subject)
    case .githubAssigned: (level, title, said) = (.wrote, "You were assigned", subject)
    case .githubMention, .githubComment:
      level = .wrote
      if let person = notice.people.first { (mark, who, session, title, said) = (.person(notice), person, place, nil, notice.preview) }
    case .githubCIFailed: status = .failed
    default: if notice.preview != subject { body = notice.preview }
    }
  }

  private mutating func claude(_ notice: Notice, session name: String?) {
    session = name
    if case .terminal(let surface, let cwd) = notice.target, surface != nil || cwd != nil { open = .terminal }
    let words = notice.preview.hasSuffix(".") ? String(notice.preview.dropLast()) : notice.preview
    switch notice.kind {
    case .claudeNeedsInput:
      (level, status, title, isLater) = (.asks, .asks, words, true)
    case .claudeMessage:
      (who, title, body) = (notice.place ?? "Claude", notice.title, notice.preview.isEmpty ? nil : notice.preview)
      if notice.meta[ChannelNotices.openCardMeta] != nil { open = Open("Read it", .file) }
      if case .terminal(_, let cwd) = notice.target, Self.isAutomation(cwd) { (mark, session, open) = (.icon(.automations), nil, nil) }
    case .terminalAlert: (session, title) = (notice.place, words)
    default: title = words
    }
  }

  private mutating func ticket(_ notice: Notice) {
    session = notice.meta["about"] ?? notice.preview
    switch notice.kind {
    case .ticketSuggestion:
      let first = notice.actions?.first?.title ?? "", evidence = notice.place ?? ""
      title = if first.hasPrefix("Move to ") { "\(evidence). Move it to \(first.dropFirst(8))?" }
        else if first == "Still on it" { "\(evidence). \(first)?" } else { evidence }
      if case .link = notice.target { menu = [Notice.Action(id: Self.openID, title: "Open ticket")] }
      menu += notice.moreActions ?? []
    default:
      title = notice.place
      body = notice.meta["reason"] ?? notice.preview
      if notice.kind == .ticketFailed { status = .failed }
      if notice.meta["about"] == nil { session = nil }
    }
  }

  private mutating func automation(_ notice: Notice) {
    let detail = notice.meta["detail"].flatMap { $0.isEmpty ? nil : $0 }, step = notice.meta["step"] ?? ""
    let ids = (notice.actions ?? []).map(\.id)
    if notice.kind == .automationApproval {
      (level, status) = (.asks, .asks)
      guard ids == [AutomationNotices.Action.openRun.rawValue] else {
        (title, code, stacks) = ("Run the step “\(step)”?", detail, true)
        return
      }
      // Answered on its page.
      let words = (detail ?? notice.preview).components(separatedBy: "\n\n")
      (title, body, answers) = (words[0], words.count > 1 ? words.dropFirst().joined(separator: "\n\n") : nil, [])
      open = Open("Open run", .automations)
      return
    }
    status = .failed
    let place = notice.place ?? ""
    title = !step.isEmpty && place.hasSuffix(" at \(step)") ? "\(place.dropLast(step.count))“\(step)”" : place
    title = title.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    // What the run printed, or why it never started.
    if ids.isEmpty || detail == nil { body = notice.preview == place ? nil : notice.preview } else { code = detail }
  }

  /// The menu's own "Open ticket", beside the source's actions.
  public static let openID = "card.open"

  /// It works in Glance's automations folder: a script of the user's, not a terminal session.
  public static func isAutomation(_ folder: String?) -> Bool {
    folder?.contains("/Application Support/Glance/Automations/") == true
  }
}

// MARK: - Input required

extension CardFace {
  /// Claude Code's own dialog in a split, its answers typed into it.
  public static func of(_ prompt: PendingPrompt, session: String? = nil) -> CardFace {
    var face = CardFace(mark: .icon(.terminal), who: prompt.project, status: .asks)
    (face.level, face.session, face.isLater, face.open) = (.asks, session, true, .terminal)
    let question = prompt.screen.question
    face.title = switch prompt.call.name {
    case "Bash": "Run this command?"
    case "Edit", "MultiEdit": "Make this edit?"
    case "ExitPlanMode": "Ready to build this plan?"
    case let tool where prompt.kind == .permission && (question == nil || question == "Do you want to proceed?"): "Let Claude use \(tool)?"
    default: question ?? "Claude needs you"
    }
    switch PromptDetails.of(prompt) {
    case .command(let text): face.code = text
    case .fields(let lines), .screen(let lines): face.code = lines.joined(separator: "\n")
    case .edit(let path, let added, let removed):
      let folder = prompt.cwd + "/"
      face.edit = Edit(path: path.hasPrefix(folder) ? String(path.dropFirst(folder.count)) : path, added: added, removed: removed)
    case .plan(let markdown): face.plan = markdown
    case .none: break
    }
    let deny = PromptKeys.denyNumber(prompt.screen), ticks = prompt.screen.options.contains { $0.checked != nil }
    face.answers = prompt.shownAnswers.map { shown in
      let key: Key? = if prompt.kind == .permission {
        shown.option.number == 1 ? .allow : shown.option.number == deny ? .deny : nil
      } else {
        shown.position < 4 ? .choice(shown.position) : nil
      }
      return Answer(shown.option.label.components(separatedBy: " · ")[0], key: key, ticked: shown.option.checked)
    }
    face.stacks = prompt.kind != .question
    face.submits = ticks && PromptKeys.keys(.submit, kind: prompt.kind, screen: prompt.screen) != nil
    if PromptKeys.keys(.note("x"), kind: prompt.kind, screen: prompt.screen) != nil {
      face.field = switch prompt.kind {
      case .permission: "Or tell Claude what to do instead"
      case .plan: "Or say what should change"
      case .question: face.answers.isEmpty ? "Type an answer" : "Or type your own answer"
      }
      face.hears = !ticks
    }
    return face
  }

  /// A question, a nudge or a permission through Glance itself. `name`: its Claude session's.
  public static func of(_ card: ChannelBook.Card, from session: ChannelBook.Session?, name: String? = nil) -> CardFace {
    let automation = isAutomation(session?.projectDir), glance = session?.assistant == true
    var face = CardFace(mark: glance ? .glance : .icon(automation ? .automations : .terminal), who: session?.label ?? "Claude",
                        status: .asks)
    (face.level, face.title, face.body, face.hearsAnywhere, face.hears) = (.asks, card.title, card.body, true, true)
    if session?.surface != nil, !glance { (face.session, face.open) = (name, .terminal) }
    switch card.kind {
    case .question(let choices, let allowText):
      face.answers = numbered(choices)
      if allowText { face.field = choices.isEmpty ? "Type an answer" : "Or type your own answer" }
    case .nudge(let actions):
      (face.level, face.waits, face.status) = (.rest, true, .age(card.created))
      face.answers = numbered(actions)
      if session?.channel == true { face.field = "Message \(face.who)" }
    case .permission(_, _, let input):
      face.code = input
      face.answers = [Answer("Allow", key: .allow), Answer("Deny", key: .deny)]
    }
    if card.stoppedWaiting { face.note = "Claude stopped waiting. You can still answer." }
    return face
  }

  /// The dialog went before its answer could be typed.
  public mutating func answeredElsewhere() {
    (level, answers, field, submits, hears, open) = (.rest, [], nil, false, false, nil)
    note = "Answered in the terminal"
  }
}

extension PendingPrompt {
  /// One answer the card shows as a button: the Nth shown is the one ⌥N gives.
  public struct Shown: Identifiable {
    public let position: Int
    public let option: PromptOption
    public let answer: PromptAnswer
    public var id: Int { option.number }
  }

  /// The options shown as buttons: reachable by keys, not the free-text row (the text field is that), and not a
  /// Submit row when the Submit button shows. The view and the hotkeys both use this.
  public var shownAnswers: [Shown] {
    let multi = screen.options.contains { $0.checked != nil }
    let submit = multi && PromptKeys.keys(.submit, kind: kind, screen: screen) != nil
    var shown: [Shown] = []
    for option in screen.options {
      if PromptScreen.isFreeText(option.label) { continue }
      if submit, option.checked == nil, PromptKeys.isSubmit(option.label) { continue }
      let answer: PromptAnswer = option.checked != nil ? .toggle(option.number) : .option(option.number)
      guard PromptKeys.keys(answer, kind: kind, screen: screen) != nil else { continue }
      shown.append(Shown(position: shown.count, option: option, answer: answer))
    }
    return shown
  }
}

// MARK: - Said to it

extension CardFace {
  public enum Heard: Equatable, Sendable { case answer(Int), text(String), unclear(String) }

  /// What the user's words mean for this card.
  public func heard(_ words: String) -> Heard {
    let allow = answers.firstIndex { $0.key == .allow }, deny = answers.firstIndex { $0.key == .deny }
    if allow != nil || deny != nil {
      switch (SpokenAnswer.permission(words), allow, deny) {
      case (.allow, let index?, _), (.deny, _, let index?): return .answer(index)
      // More than a yes or a no: it's for Claude.
      default:
        let isLong = SpokenAnswer.normalize(words).split(separator: " ").count > 4
        return field != nil && isLong ? .text(words) : .unclear("I didn't catch that. Say allow or deny.")
      }
    }
    // Words typed on a nudge are a message to the session; said, they pick a button.
    switch SpokenAnswer.match(words, choices: answers.map(\.title), allowText: field != nil && level == .asks) {
    case .choice(let index): return .answer(index)
    case .text(let said): return .text(said)
    default: return .unclear("I didn't catch that. Hold fn and say one of the answers.")
    }
  }
}
