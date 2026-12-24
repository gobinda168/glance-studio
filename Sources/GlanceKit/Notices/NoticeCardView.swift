import GlanceCore
import SwiftUI

/// Everything a press on the card can mean. What it does is up to whoever put the card up.
enum CardAct: Equatable {
  case answer(Int), text(String), submit, open, reply, explain, close, menu(String), row(String, String?)
}

/// What the microphone is making of an answer.
struct CardVoice: Equatable {
  var isListening = false
  var partial: String?
  var isTranscribing = false
  /// "Heard: … · Undo", before it's sent.
  var heard: String?
  var error: String?

  var line: String? {
    if let error { return error }
    if let heard { return "Heard: \(heard)" }
    if isTranscribing { return "Transcribing…" }
    return isListening ? "Listening… " + (partial ?? "") : nil
  }
}

/// The card, whatever it's about (the replica's `cards.js`): one left edge, one main action, and what waits behind it below.
struct NoticeCardsView: View {
  @ObservedObject var cards: NoticeCards
  let measured: (CGSize) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(spacing: 8) {
      if let face = cards.face, let id = cards.id {
        NoticeCardView(face: face, voice: cards.voice, message: cards.message, isMuted: face.explains && cards.reads ? cards.isMuted : nil, isShown: cards.isVisible,
                       draft: $cards.draft, focus: cards.focus, act: { cards.act($0) }, cards: cards)
          .id(id)
          .transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .modifier(active: Rise(on: true, offset: -14, scale: 0.97, blur: 5), identity: Rise(on: false, offset: 0, scale: 1, blur: 0)),
            removal: .opacity))
        if cards.more > 0 || cards.canClear {
          HStack(spacing: 8) {
            if cards.more > 0 {
              StackChip("+\(cards.more) more", detail: cards.next.map { "next: \($0)" }, label: "\(cards.more) more. Show the next") { cards.showNext() }
            }
            if cards.canClear {
              StackChip("Clear all", label: "Clear all. They stay in Notifications, and anything waiting for your answer stays here") { cards.clear() }
            }
          }
        }
      }
    }
    .frame(width: NoticeCards.width)
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: measured)
    .padding(NoticeCards.margin)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }
}

struct NoticeCardView: View {
  let face: CardFace
  var voice = CardVoice()
  var message: PetMessageModel?
  /// Whether messages are read aloud; nil without the button.
  var isMuted: Bool?
  /// Its window is up. A hidden window's timeline keeps drawing, so the glow stops with it.
  var isShown = true
  @Binding var draft: String
  var focus = 0
  let act: (CardAct) -> Void
  weak var cards: NoticeCards?
  @State private var isHovered = false
  @State private var flares = true
  @FocusState private var isTyping: Bool
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
  private var goes: Bool { face.open != nil && step == nil }
  private var step: PetMessage.Step? { message.flatMap { $0.step == .arrive ? nil : $0.step } }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      header
      if let message, step != nil { MessageSteps(model: message, reply: message.reply, cards: cards) } else { content }
    }
    .padding(EdgeInsets(top: 12, leading: 14, bottom: 14, trailing: 14))
    .frame(width: NoticeCards.width, alignment: .leading)
    .background { if goes, isHovered { Self.shape.fill(Color.primary.opacity(0.05)) } }
    .contentShape(Self.shape)
    // Its texts and fields take their own clicks first.
    .gesture(TapGesture().onEnded { act(.open) }, including: goes ? .all : .subviews)
    .modifier(CardSurface(shape: Self.shape, solid: reduceTransparency))
    .overlay {
      if face.glows { IntelligenceGlow(shape: Self.shape, live: isShown && !reduceMotion, flare: false, part: .edge) } else {
        Self.shape.strokeBorder(CardMotion.rim, lineWidth: 1).allowsHitTesting(false)
      }
    }
    .background { if face.glows { IntelligenceGlow(shape: Self.shape, live: isShown && !reduceMotion, flare: flares, part: .bloom) } }
    .shadow(color: GlanceColor.rgb(0x1A0F0A).opacity(0.34), radius: 15, y: 8)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.16), value: isHovered)
    .task {
      try? await Task.sleep(for: .seconds(0.5))
      withAnimation(.easeOut(duration: 1.4)) { flares = false }
    }
    .onChange(of: focus) { isTyping = true }
    .onChange(of: isTyping) { cards?.refresh() }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(face.who)\(face.level == .asks ? ", input required" : ""): \(face.title ?? face.said ?? "")")
    .accessibilityAction(.escape) { act(.close) }
  }

  // MARK: Who

  private var header: some View {
    HStack(spacing: 8) {
      mark
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text((step == .draft || step == .sent ? "To " : "") + face.who).font(GlanceFont.sans(12, .semibold)).foregroundStyle(GlanceColor.ink)
          .layoutPriority(1)
          .accessibilityAddTraits(.isHeader)
        if let session = face.session, !session.isEmpty {
          Text(session).font(GlanceFont.sans(12)).foregroundStyle(GlanceColor.muted).help(session)
        }
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      status.fixedSize()
      if let isMuted {
        IconButton(label: isMuted ? "Turn the voice on" : "Turn the voice off", action: { cards?.mute(!isMuted) }) {
          NoticeGlyph(.speaker, size: 12)
            .overlay { if isMuted { Capsule().frame(width: 15, height: 1.5).rotationEffect(.degrees(-45)) } }
            .opacity(isMuted ? 0.5 : 1)
        }
      }
      DismissButton(label: face.isLater ? "Later" : "Close") { act(.close) }.help(face.isLater ? "Later" : "Close")
    }
    .frame(height: 24)
    .padding(.trailing, -4)
  }

  @ViewBuilder private var mark: some View {
    let tile = RoundedRectangle(cornerRadius: 6, style: .continuous)
    switch face.mark {
    case .person(let notice):
      NoticeAvatar(notice: notice, size: 22).overlay(alignment: .bottomTrailing) {
        NoticeGlyph(CardFace.icon(notice.source), size: 8).foregroundStyle(GlanceColor.ink)
          .frame(width: 13, height: 13)
          .background(Circle().fill(GlanceColor.solid))
          .overlay(Circle().strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
          .offset(x: 4, y: 3)
      }
    case .icon(let icon):
      NoticeGlyph(icon, size: 13).foregroundStyle(GlanceColor.ink).frame(width: 22, height: 22).background(tile.fill(Color.primary.opacity(0.08)))
    case .glance:
      Circle().fill(GlanceColor.coral).frame(width: 8, height: 8).frame(width: 22, height: 22).background(tile.fill(Color.primary.opacity(0.08)))
        .accessibilityHidden(true)
    }
  }

  @ViewBuilder private var status: some View {
    switch face.status {
    case .asks:
      HStack(spacing: 6) {
        Circle().strokeBorder(GlanceColor.warnInk, lineWidth: 2).frame(width: 7, height: 7).accessibilityHidden(true)
        Text("Input required").font(GlanceFont.sans(12, .medium)).foregroundStyle(GlanceColor.warnInk)
      }
    case .failed: Text("Failed").font(GlanceFont.sans(12, .medium)).foregroundStyle(GlanceColor.criticalInk)
    case .age(let date), .starts(let date):
      TimelineView(.periodic(from: .now, by: 15)) { context in
        if case .starts = face.status {
          Text(MeetingAgenda.countdown(start: date, now: context.date)).font(GlanceFont.sans(12, .medium)).foregroundStyle(GlanceColor.coralInk)
        } else {
          Text(CardMotion.age(date, now: context.date)).font(GlanceFont.sans(12)).foregroundStyle(GlanceColor.muted)
        }
      }
      .monospacedDigit()
    }
  }

  // MARK: What

  @ViewBuilder private var content: some View {
    HStack(spacing: 12) {
      words.frame(maxWidth: .infinity, alignment: .leading)
      if face.isInline { buttons }
    }
    if let code = face.code { CodeBlock(maxHeight: 96) { Text(code).font(GlanceFont.mono(11.5)) } }
    if let edit = face.edit {
      HStack(spacing: 8) {
        Text(edit.path).foregroundStyle(GlanceColor.body).lineLimit(1).truncationMode(.head).help(edit.path).frame(maxWidth: .infinity, alignment: .leading)
        Text("+\(edit.added)").foregroundStyle(GlanceColor.okInk)
        Text("−\(edit.removed)").foregroundStyle(GlanceColor.criticalInk)
      }
      .font(GlanceFont.mono(11.5, .medium))
      .modifier(CodeBox())
    }
    if let plan = face.plan { CodeBlock(maxHeight: 180) { Text(plan).font(GlanceFont.sans(12.5)) } }
    if !face.rows.isEmpty { TicketRows(rows: face.rows, hasMain: face.answers.isEmpty, act: act) }
    if face.listsAnswers { answerRows }
    if let hint = face.field, voice.line == nil || voice.error != nil { field(hint) }
    voiceLine
    if !face.isInline, hasBottom {
      HStack(spacing: 8) {
        if !face.menu.isEmpty { more } else if let open = face.open, !face.onlyOpens { openButton(open, isMain: false) }
        Spacer(minLength: 0)
        buttons
      }
    }
  }

  private var hasBottom: Bool {
    face.open != nil || !face.menu.isEmpty || face.replies || face.submits || (!face.answers.isEmpty && !face.listsAnswers)
  }

  @ViewBuilder private var words: some View {
    CardMessage(spacing: 4) {
      if let title = face.title { Text(title).font(GlanceFont.sans(13.5, .semibold)).foregroundStyle(GlanceColor.ink) }
      if let said = face.said { Text(said).font(GlanceFont.sans(13)).foregroundStyle(GlanceColor.ink).lineLimit(3) }
      if let work = face.work {
        HStack(spacing: 8) {
          ProgressView().controlSize(.mini)
          Text(work).font(GlanceFont.sans(12.5)).foregroundStyle(GlanceColor.body)
        }
      } else if let problem = face.problem {
        Text(problem).font(GlanceFont.sans(12.5)).foregroundStyle(GlanceColor.criticalInk)
      } else if let body = face.body {
        Text(body).font(GlanceFont.sans(12.5)).foregroundStyle(GlanceColor.body).lineSpacing(2)
      }
      if let note = face.note { Text(note).font(GlanceFont.sans(12.5)).foregroundStyle(GlanceColor.muted) }
    }
  }

  // MARK: Answers

  /// The main one on the right.
  @ViewBuilder private var buttons: some View {
    if face.replies {
      if face.explains { button("Explain") { act(.explain) } }
      button("Reply", key: .reply, isMain: true) { act(.reply) }
    } else if face.submits {
      button("Submit", isMain: true) { act(.submit) }
    } else if face.onlyOpens, let open = face.open {
      openButton(open, isMain: true)
    } else if !face.listsAnswers {
      ForEach(Array(face.answers.enumerated()).reversed(), id: \.offset) { index, answer in
        button(answer.title, key: answer.key, isMain: index == face.mainAnswer) { act(.answer(index)) }.disabled(answer.isOff)
      }
    }
  }

  private func button(_ title: String, key: CardFace.Key? = nil, isMain: Bool = false, _ action: @escaping () -> Void) -> some View {
    GlanceButton(title, hint: key?.hint, style: isMain ? .primary : .secondary, label: "\(title), \(face.who)", cornerRadius: 7, action: action)
  }

  private func openButton(_ open: CardFace.Open, isMain: Bool) -> some View {
    GlanceButton(open.title, icon: isMain ? nil : open.icon, hint: CardFace.Key.open.hint, style: isMain ? .primary : .quiet,
                 label: "\(open.title), \(face.who)", cornerRadius: 7) { act(.open) }
      .padding(.leading, isMain ? 0 : -12)
  }

  private var more: some View {
    Menu {
      ForEach(face.menu, id: \.id) { item in Button(item.title) { act(.menu(item.id)) } }
    } label: {
      NoticeGlyph(.more, size: 14).foregroundStyle(GlanceColor.muted).frame(width: 28, height: 28).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .padding(.leading, -6)
    .accessibilityLabel("More for \(face.who)")
  }

  private var answerRows: some View {
    VStack(spacing: 6) {
      ForEach(Array(face.answers.enumerated()), id: \.offset) { index, answer in
        AnswerRow(answer: answer, isMain: index == face.mainAnswer) { act(.answer(index)) }.disabled(answer.isOff)
      }
    }
  }

  private func field(_ hint: String) -> some View {
    HStack(spacing: 8) {
      TextField(hint, text: $draft)
        .textFieldStyle(.plain).font(GlanceFont.sans(13)).foregroundStyle(GlanceColor.ink)
        .focused($isTyping)
        .onSubmit { act(.text(draft)) }
        .accessibilityLabel("\(hint), \(face.who)")
      if face.hears, face.level == .asks {
        NoticeGlyph(.mic, size: 12)
        Text("Hold fn").font(GlanceFont.sans(11.5))
      }
    }
    .foregroundStyle(GlanceColor.muted)
    .padding(.horizontal, 10)
    .frame(height: 32)
    .modifier(FieldBox(isFocused: isTyping))
  }

  @ViewBuilder private var voiceLine: some View {
    if let line = voice.line ?? (face.hears && face.field == nil && face.keys.contains(.allow) ? "Hold fn and say allow or deny" : nil) {
      HStack(spacing: 6) {
        if voice.error == nil { NoticeGlyph(.mic, size: 12) }
        Text(line).lineLimit(2)
        if voice.heard != nil {
          Button("Undo") { cards?.undoVoice() }.buttonStyle(.plain).font(GlanceFont.sans(11.5, .medium)).foregroundStyle(GlanceColor.coralInk)
        }
      }
      .font(GlanceFont.sans(11.5))
      .foregroundStyle(voice.error == nil ? GlanceColor.muted : GlanceColor.criticalInk)
      .accessibilityElement(children: .contain)
    }
  }
}

// MARK: - A message's reply, step by step

/// Explain → what to say back → the draft → sent, in the same card. `PetMessageModel` has the rules; nothing is sent but the
/// words on screen, after a yes to them.
private struct MessageSteps: View {
  @ObservedObject var model: PetMessageModel
  @ObservedObject var reply: QuickReplyModel
  weak var cards: NoticeCards?
  @State private var showsMessage = false
  @State private var answer = ""
  @State private var copied = false
  @FocusState private var isTyping: Bool

  private static let draftLines = 8
  private static let lineHeight: CGFloat = {
    let font = NSFont(name: "DMSans-Regular", size: 13) ?? .systemFont(ofSize: 13)
    return NSLayoutManager().defaultLineHeight(for: font)
  }()

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      switch model.step {
      case .arrive: EmptyView()
      case .thinking: working("One moment")
      case .explain: explain
      case .draft: draft
      case .sent:
        HStack(spacing: 8) {
          NoticeGlyph(.check, size: 12)
          Text("Sent to \(model.who)").font(GlanceFont.sans(12.5, .medium))
        }
        .foregroundStyle(GlanceColor.okInk)
      }
    }
    .onChange(of: isTyping) { cards?.refresh() }
    .onChange(of: model.step) { cards?.stepChanged() }
  }

  private func working(_ text: String) -> some View {
    HStack(spacing: 8) {
      ProgressView().controlSize(.mini)
      Text(text).font(GlanceFont.sans(12.5)).foregroundStyle(GlanceColor.body)
    }
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var explain: some View {
    CardMessage {
      if !model.about.isEmpty { Text(model.about).font(GlanceFont.sans(13.5, .semibold)).foregroundStyle(GlanceColor.ink) }
      if showsMessage || model.about.isEmpty { Text(model.notice.preview).font(GlanceFont.sans(13)).foregroundStyle(GlanceColor.body) }
    }
    if !showsMessage, !model.about.isEmpty {
      Button("Show the message") { showsMessage = true }
        .buttonStyle(.plain).font(GlanceFont.sans(12, .medium)).foregroundStyle(GlanceColor.muted)
    }
    tip
    HStack(spacing: 8) {
      TextField("What should I say back?", text: $answer)
        .textFieldStyle(.plain).font(GlanceFont.sans(13)).foregroundStyle(GlanceColor.ink)
        .focused($isTyping)
        .onSubmit {
          let text = answer
          answer = ""
          model.typed(text)
        }
        .padding(.horizontal, 10).frame(height: 32)
        .modifier(FieldBox(isFocused: isTyping))
      talk
    }
  }

  @ViewBuilder private var draft: some View {
    TextField("Your reply", text: Binding(get: { reply.draft }, set: { model.edited($0) }), axis: .vertical)
      .lineLimit(1...Self.draftLines)
      .textFieldStyle(.plain).font(GlanceFont.sans(13)).foregroundStyle(GlanceColor.ink)
      .focused($isTyping)
      .disabled(reply.sending)
      .padding(.horizontal, 10).padding(.vertical, 8)
      .modifier(FieldBox(isFocused: isTyping))
      // Taller than the field shows: a spoken yes would be to words out of sight.
      .background(alignment: .top) {
        Text(reply.draft + " ").font(GlanceFont.sans(13)).padding(.horizontal, 10).fixedSize(horizontal: false, vertical: true).hidden()
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.hidesText = $0 > Self.lineHeight * CGFloat(Self.draftLines - 1) + 1 }
          .accessibilityHidden(true)
      }
      .accessibilityLabel("Your reply to \(model.who)")
    if reply.sending { working("Sending…") } else {
      tip
      HStack(spacing: 8) {
        talk
        Spacer(minLength: 0)
        if failed {
          GlanceButton(copied ? "Copied" : "Copy", style: .secondary, cornerRadius: 7) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(reply.draft, forType: .string)
            copied = true
          }
        }
        // ⌘↩ goes to the app in front until the keyboard is here.
        GlanceButton(failed && reply.cannotSend == nil ? "Try again" : "Send", hint: isTyping ? "⌘↩" : nil, style: .primary, cornerRadius: 7) { cards?.send() }
          .disabled(!reply.canSend || reply.cannotSend != nil)
      }
    }
  }

  private var failed: Bool {
    if case .failed = reply.sendResult { return true }
    return reply.cannotSend != nil
  }

  /// One line: what was heard or went wrong, else the question.
  @ViewBuilder private var tip: some View {
    if model.sendingSoon {
      HStack(spacing: 6) {
        Text("Heard “send it”. Sending…").foregroundStyle(GlanceColor.body)
        Button("Undo") { model.cancelSoon() }.buttonStyle(.plain).foregroundStyle(GlanceColor.coralInk)
      }
      .font(GlanceFont.sans(12.5))
    } else if let text = reply.voiceError ?? model.note {
      Text(text).font(GlanceFont.sans(12.5)).foregroundStyle(failed || reply.voiceError != nil ? GlanceColor.criticalInk : GlanceColor.body)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var talk: some View {
    HoldToTalk(title: reply.listening ? reply.partial ?? "Listening" : reply.transcribing ? "One moment" : "Hold to talk", isOn: reply.listening,
               press: { cards?.press() }, release: { cards?.release() })
  }
}

/// Down: the microphone opens. Up: the words are taken. fn does the same while the pointer is on the card.
private struct HoldToTalk: View {
  let title: String
  let isOn: Bool
  let press: () -> Void
  let release: () -> Void
  @State private var isDown = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    HStack(spacing: 8) {
      NoticeGlyph(.mic, size: 13)
      Text(title).font(GlanceFont.sans(12, .medium)).lineLimit(1).truncationMode(.head)
    }
    .foregroundStyle(isOn ? GlanceColor.rgb(0x1C1A17) : GlanceColor.ink)
    .padding(.horizontal, 12).frame(height: 28)
    .background(shape.fill(isOn ? GlanceColor.coral : isDown ? Color.primary.opacity(0.08) : .clear))
    .overlay { if !isOn { shape.strokeBorder(Color.primary.opacity(0.18), lineWidth: 1) } }
    .contentShape(shape)
    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in set(true) }.onEnded { _ in set(false) })
    .onDisappear { set(false) }
    .help("Hold it, or hold fn with the pointer here, and talk")
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
    .accessibilityAddTraits(.isButton)
    .accessibilityHint("Press once to talk, and again when done")
    .accessibilityAction { set(!isDown) }
  }

  private func set(_ on: Bool) {
    guard on != isDown else { return }
    isDown = on
    on ? press() : release()
  }
}

// MARK: - Pieces

private struct AnswerRow: View {
  let answer: CardFace.Answer
  let isMain: Bool
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let dark = GlanceColor.rgb(0x1C1A17)
    Button(action: action) {
      HStack(spacing: 10) {
        if let ticked = answer.ticked {
          RoundedRectangle(cornerRadius: 4, style: .continuous).fill(ticked ? GlanceColor.coral : .clear).frame(width: 16, height: 16)
            .overlay {
              if ticked { NoticeGlyph(.check, size: 11).foregroundStyle(dark) } else {
                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.3), lineWidth: 1)
              }
            }
        }
        Text(answer.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        if let key = answer.key {
          Text(key.hint).font(GlanceFont.mono(11)).foregroundStyle(isMain ? dark.opacity(0.78) : GlanceColor.muted).accessibilityHidden(true)
        }
      }
      .font(GlanceFont.sans(12.5, isMain ? .semibold : .medium))
      .foregroundStyle(isMain ? dark : GlanceColor.ink)
      .padding(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 10))
      .frame(minHeight: 34)
      .background(shape.fill(isMain ? (isHovered ? GlanceColor.rgb(0xEE7650) : GlanceColor.coral) : Color.primary.opacity(isHovered ? 0.08 : 0)))
      .overlay { if !isMain { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) } }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.16), value: isHovered)
    .accessibilityLabel(answer.title)
    .accessibilityAddTraits(answer.ticked == true ? .isSelected : [])
  }
}

/// A ticket each, its action beside it.
private struct TicketRows: View {
  let rows: [CardFace.Row]
  let hasMain: Bool
  let act: (CardAct) -> Void

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        HStack(spacing: 10) {
          Text(row.key).font(GlanceFont.mono(11.5)).foregroundStyle(GlanceColor.muted).lineLimit(1).minimumScaleFactor(0.8).frame(width: 48, alignment: .leading)
          VStack(alignment: .leading, spacing: 1) {
            Text(row.title).font(GlanceFont.sans(12.5, .medium)).foregroundStyle(GlanceColor.ink)
            if !row.detail.isEmpty { Text(row.detail).font(GlanceFont.sans(12)).foregroundStyle(GlanceColor.muted) }
          }
          .lineLimit(1)
          .help(row.title)
          .frame(maxWidth: .infinity, alignment: .leading)
          trailing(row, isMain: hasMain && index == 0)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
      }
    }
  }

  @ViewBuilder private func trailing(_ row: CardFace.Row, isMain: Bool) -> some View {
    switch row.act {
    case .button(let title):
      GlanceButton(title, style: isMain ? .primary : .secondary, label: "\(title), \(row.key)", height: 26, cornerRadius: 7) { act(.row(row.id, nil)) }
        .fixedSize()
    case .choose(let options):
      Menu {
        ForEach(options, id: \.id) { option in Button(option.title) { act(.row(row.id, option.id)) } }
      } label: {
        Text("Status…").font(GlanceFont.sans(12, .medium)).foregroundStyle(GlanceColor.ink)
      }
      .menuStyle(.borderlessButton).fixedSize()
      .accessibilityLabel("Change \(row.key)'s status")
    case .moving: ProgressView().controlSize(.small).frame(height: 26)
    case .done(let status):
      HStack(spacing: 5) {
        NoticeGlyph(.check, size: 11)
        Text(status).font(GlanceFont.sans(12, .medium))
      }
      .foregroundStyle(GlanceColor.okInk).fixedSize()
    }
  }
}

/// A command, a tool's fields, a plan: in full, scrolling past `maxHeight`.
private struct CodeBlock<Content: View>: View {
  let maxHeight: CGFloat
  @ViewBuilder let content: Content

  var body: some View {
    CardMessage(maxHeight: maxHeight - 16) { content.foregroundStyle(GlanceColor.body).lineSpacing(2) }.modifier(CodeBox())
  }
}

private struct CodeBox: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    content.padding(.horizontal, 10).padding(.vertical, 8)
      .background(shape.fill(scheme == .dark ? Color.black.opacity(0.24) : Color.primary.opacity(0.06)))
      .overlay(shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
  }
}

private struct FieldBox: ViewModifier {
  let isFocused: Bool

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    content.background(shape.fill(Color.primary.opacity(0.06)))
      .overlay(shape.strokeBorder(isFocused ? GlanceColor.coral : Color.primary.opacity(0.10), lineWidth: 1))
  }
}

/// A round 24 pt button like ✕.
private struct IconButton<Icon: View>: View {
  let label: String
  let action: () -> Void
  @ViewBuilder let icon: Icon
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      icon.foregroundStyle(isHovered ? GlanceColor.ink : GlanceColor.muted).frame(width: 24, height: 24)
        .background(Circle().fill(Color.primary.opacity(isHovered ? 0.10 : 0))).contentShape(Circle())
    }
    .buttonStyle(.plain).focusEffectDisabled()
    .onHover { isHovered = $0 }
    .animation(.easeOut(duration: 0.16), value: isHovered)
    .help(label)
    .accessibilityLabel(label)
  }
}
