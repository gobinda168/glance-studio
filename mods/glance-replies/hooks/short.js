// The three drawings of Glance's short replies: ```flow (boxes and arrows, one row per line), ```options (a card per
// choice; pressing one writes its name in the prompt) and ```suggest (work Claude noticed). They are read by the same
// rules as GlanceCore's ReplyFlow, ReplyOptions and TaskSuggestion, so the terminal and Hyperviz show the same thing.

const lines = (text) => text.split('\n').map((line) => line.trim()).filter(Boolean)
const GOOD = '✓✔✅', BAD = '✗✘❌'

export function parseFlow(text) {
  const rows = []
  for (const line of lines(text)) {
    const parts = line.replaceAll('->', '→').split('→').map((part) => part.trim())
    if (parts.length < 2 || parts.length > 5) return null
    let name = ''
    const colon = parts[0].indexOf(': ')
    if (colon >= 0 && colon <= 20) { name = parts[0].slice(0, colon); parts[0] = parts[0].slice(colon + 2).trim() }
    const boxes = parts.map((part) => {
      const last = [...part].at(-1) ?? ''
      const end = GOOD.includes(last) && last ? 'good' : BAD.includes(last) && last ? 'bad' : ''
      return { text: end ? [...part].slice(0, -1).join('').trim() : part, end }
    })
    if (boxes.some((box) => !box.text)) return null
    rows.push({ name, boxes })
  }
  return rows.length >= 1 && rows.length <= 4 ? rows : null
}

export function parseOptions(text) {
  let question = ''
  const choices = []
  for (const line of lines(text)) {
    const mark = line.slice(0, 2), rest = line.slice(2).trim()
    if (mark === '* ') choices.push({ name: rest.replace(/\(my pick\)(?!.*\(my pick\))/i, '').trim(), isPick: /\(my pick\)/i.test(rest), notes: [] })
    else if ((mark === '+ ' || mark === '- ') && choices.length) choices.at(-1).notes.push({ mark: mark[0], text: rest })
    else if (!question && !choices.length && mark !== '+ ' && mark !== '- ') question = line
    else return null
  }
  return choices.length >= 2 && choices.length <= 4 && choices.every((choice) => choice.name) ? { question, choices } : null
}

export const parseSuggest = (text) => lines(text).map((line) => {
  const colon = line.indexOf(': ')
  return colon < 0 ? { title: line, why: '' } : { title: line.slice(0, colon), why: line.slice(colon + 2).trim() }
})

// Words as the terminal shows them: `code` without its backticks.
const plain = (text) => text.replace(/`([^`]+)`/g, '$1')
const width = (text) => [...plain(text)].length
const longest = (text) => Math.max(...plain(text).split(/\s+/).map((word) => [...word].length))

// A line's words in lines of at most `most` columns; `code` stays in one piece with its backticks (drawn without them).
function wrap(text, most) {
  const out = []
  for (const word of text.match(/`[^`]+`\S*|\S+/g) ?? []) {
    const line = out.at(-1)
    if (line !== undefined && width(line) + 1 + width(word) <= most) out[out.length - 1] = `${line} ${word}`
    else out.push(word)
  }
  return out
}

const ARROW = 5, SIDES = 4, TALL = 2
const said = (box) => (box.end === 'good' ? '✓ ' : box.end === 'bad' ? '✗ ' : '') + box.text

// A flow's columns: one a step, the same in every row, as wide as the step's longest text. With too little room the
// widest give way first, as long as every text still fits in two lines. null: no such widths, so the steps are listed.
export function flowLayout(rows, room) {
  const names = Math.max(...rows.map((row) => width(row.name)))
  const count = Math.max(...rows.map((row) => row.boxes.length))
  const free = room - (names ? names + 2 : 0) - ARROW * (count - 1)
  const texts = Array.from({ length: count }, (_, i) => rows.flatMap((row) => (row.boxes[i] ? [said(row.boxes[i])] : [])))
  const fits = (i, inner) => texts[i].every((text) => { const got = wrap(text, inner); return got.length <= TALL && got.every((line) => width(line) <= inner) })
  const inner = texts.map((list) => Math.max(...list.map(width)))
  while (inner.reduce((a, b) => a + b + SIDES, 0) > free) {
    let widest = -1
    inner.forEach((w, i) => { if (fits(i, w - 1) && (widest < 0 || w > inner[widest])) widest = i })
    if (widest < 0) return null
    inner[widest]--
  }
  return { names, inner, rows: rows.map((row) => { const lines = row.boxes.map((box, i) => wrap(said(box), inner[i])); return { ...row, lines, tall: Math.max(...lines.map((l) => l.length)) } }) }
}

const PICK = "Claude's pick"

// The cards of an options block: side by side when each gets 30 columns, else one under the other; all as tall as the tallest.
export function optionCards(options, room) {
  const count = options.choices.length, across = room >= count * 32
  const wide = (across ? Math.floor(room / count) : room) - 2, inner = wide - SIDES
  const cards = options.choices.map((choice) => {
    const name = wrap(choice.name, inner)
    const beside = choice.isPick && width(name.at(-1)) + 2 + PICK.length <= inner
    const rows = name.map((text, i) => ({ kind: 'name', text, pick: beside && i === name.length - 1 }))
    if (choice.isPick && !beside) rows.push({ kind: 'pick' })
    for (const note of choice.notes) wrap(note.text, inner - 2).forEach((text, i) => rows.push({ kind: 'note', mark: i ? ' ' : note.mark, text, good: note.mark === '+' }))
    return { choice, rows }
  })
  const tall = across ? Math.max(...cards.map((card) => card.rows.length)) : 0
  return { across, wide, tall, cards }
}

const COLOR = { good: 'success', bad: 'error', '': undefined }

// `code` in a line, in the colour code has in a reply.
function words(Text, text, props = {}) {
  return Text({ ...props, children: text.split(/(`[^`]+`)/).filter(Boolean).map((part) => (/^`.+`$/.test(part) ? Text({ color: 'permission', children: [part.slice(1, -1)] }) : part)) })
}

function drawFlow({ Box, Text }, rows, room) {
  const layout = flowLayout(rows, room)
  const text = (line, one) => words(Text, line, { color: COLOR[one.end], bold: one.end !== '' })
  if (!layout) {
    const names = Math.max(...rows.map((row) => width(row.name)))
    return Box({ flexDirection: 'column', rowGap: 1, children: rows.map((row) => Box({ flexDirection: 'row', children: [
      ...(names ? [Box({ width: names + 2, flexShrink: 0, children: [Text({ dimColor: true, children: [row.name || ' '] })] })] : []),
      Box({ flexDirection: 'column', children: row.boxes.map((one, i) => Box({ flexDirection: 'row', children: [Box({ width: 2, flexShrink: 0, children: [Text({ color: 'inactive', children: [i ? '→' : ' '] })] }), text(said(one), one)] })) }),
    ] })) })
  }
  // The name, the arrows and the first line of every box share a line, however tall the row.
  return Box({ flexDirection: 'column', children: layout.rows.map((row) => Box({ flexDirection: 'row', alignItems: 'flex-start', children: [
    ...(layout.names ? [Box({ width: layout.names + 2, paddingTop: 1, flexShrink: 0, children: [Text({ dimColor: true, children: [row.name || ' '] })] })] : []),
    ...row.boxes.flatMap((one, i) => [
      ...(i ? [Box({ paddingTop: 1, flexShrink: 0, children: [Text({ color: 'inactive', children: [' ──▶ '] })] })] : []),
      Box({ flexDirection: 'column', alignItems: 'center', justifyContent: 'center', borderStyle: 'round', borderColor: COLOR[one.end] ?? 'subtle', width: layout.inner[i] + 4, height: row.tall + 2, flexShrink: 0, paddingX: 1,
        children: row.lines[i].map((line) => text(line, one)) }),
    ]),
  ] })) })
}

function drawOptions({ Box, Text, Button }, options, room, choose) {
  const { across, wide, tall, cards } = optionCards(options, room)
  const line = (row) => row.kind === 'name'
    ? Box({ flexDirection: 'row', justifyContent: 'space-between', children: [words(Text, row.text, { bold: true }), ...(row.pick ? [Text({ color: 'claude', children: [PICK] })] : [])] })
    : row.kind === 'pick' ? Text({ color: 'claude', children: [PICK] })
    : Box({ flexDirection: 'row', children: [Text({ color: row.good ? 'success' : 'error', children: [row.mark + ' '] }), words(Text, row.text, { dimColor: true })] })
  return Box({ flexDirection: 'column', rowGap: 1, children: [
    ...(options.question ? [words(Text, options.question, { bold: true })] : []),
    // A card keeps a column at its left for the pointer's bar: drawn in the gutter, so the cards line up with the text.
    Box({ marginLeft: -1, flexDirection: across ? 'row' : 'column', columnGap: 1, children: cards.map(({ choice, rows }, i) => Button({
      key: `choice:${i}`, plain: true, label: choice.name, onPress: () => choose(choice.name),
      children: [Box({ flexDirection: 'column', width: wide, ...(tall ? { height: tall + 2 } : {}), borderStyle: 'round', borderColor: choice.isPick ? 'claude' : 'subtle', paddingX: 1, children: rows.map(line) })],
    })) }),
  ] })
}

function drawSuggest({ Box, Text }, list) {
  return Box({ flexDirection: 'column', rowGap: 1, children: list.map((one) => Box({ flexDirection: 'row', children: [
    Text({ color: 'claude', children: ['✦ '] }),
    Box({ flexDirection: 'column', children: [words(Text, one.title, { bold: true }), ...(one.why ? [words(Text, one.why, { dimColor: true })] : [])] }),
  ] })) })
}

export const SHORT_BLOCKS = ['flow', 'options', 'suggest']

/** A short block as its drawing in `room` columns; null when it isn't one or doesn't fit the rules, so it shows as code. */
export function drawShort(elements, language, source, room, choose) {
  if (language === 'flow') {
    const rows = parseFlow(source)
    return rows && drawFlow(elements, rows, room)
  }
  if (language === 'options') {
    const options = parseOptions(source)
    return options && drawOptions(elements, options, room, choose)
  }
  if (language === 'suggest') {
    const list = parseSuggest(source)
    return list.length > 0 ? drawSuggest(elements, list) : null
  }
  return null
}
