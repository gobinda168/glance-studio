import { expect, test } from 'claude-code/testing'
import { flowLayout, optionCards, parseFlow, parseOptions } from '../hooks/short.js'

const REPLY = {
  plugin: 'glance-replies',
  component: 'AssistantMessage',
  requestId: 'msg-1',
  surface: 'terminal',
  viewport: { columns: 100, rows: 40, isFullscreen: false },
} as const
const ENGINE = { type: 'Text', props: {}, children: ['drawn by Claude Code'] }
const FLOW = 'Before: Tab A refreshes → Old token dies → Signed out ✗\nNow: Tab A refreshes → Both stay in ✓'
const OPTIONS = 'How should I fix it?\n* Whole cents (my pick)\n+ Always exact\n- Touches 6 files\n* Round once\n+ One line'

test('a flow is read like Hyperviz reads it', () => {
  const rows = parseFlow(FLOW)!
  expect(rows.map((row) => [row.name, row.boxes.length, row.boxes.at(-1)!.end])).toEqual([['Before', 3, 'bad'], ['Now', 2, 'good']])
  expect(parseFlow('no arrow here')).toBeNull()
  expect(parseFlow('A → → B')).toBeNull()
})

test('columns line up, give way evenly, and are listed when there is no room', () => {
  const rows = parseFlow(FLOW)!
  expect(flowLayout(rows, 96)!.inner).toEqual([15, 14, 12])
  const tight = flowLayout(rows, 58)!
  expect(tight.inner.reduce((a, b) => a + b + 4, 0) + tight.names + 2 + 10 <= 58).toBe(true)
  expect(flowLayout(rows, 24)).toBeNull()
})

test('cards stand side by side with room, else under each other', () => {
  const options = parseOptions(OPTIONS)!
  expect(options.choices.map((choice) => choice.isPick)).toEqual([true, false])
  expect(optionCards(options, 96).across).toBe(true)
  expect(optionCards(options, 50).across).toBe(false)
  expect(parseOptions('* only one')).toBeNull()
})

test('a finished reply draws the blocks, without a Copy row', async ($, on) => {
  on('ui.render', () => ENGINE)
  const ui = await $.ui.mount({ ...REPLY, props: { text: `Done.\n\n\`\`\`flow\n${FLOW}\n\`\`\``, isFirstOfReply: true } })
  expect(await ui.find({ type: 'Text', text: '✗ Signed out' })).toBeDefined()
  expect(await ui.find({ type: 'Text', text: ' ──▶ ' })).toBeDefined()
  expect(await ui.find({ type: 'Button', label: '⧉ Copy' })).toBeUndefined()
})

test('pressing a card writes its name in the prompt', async ($, on) => {
  on('ui.render', () => ENGINE)
  const filled: string[] = []
  on('prompt.fill', ($, e) => {
    filled.push(e.text)
    return { isFilled: true, text: e.text, cursor: e.text.length }
  })
  const ui = await $.ui.mount({ ...REPLY, props: { text: `\`\`\`options\n${OPTIONS}\n\`\`\``, isFirstOfReply: true } })
  await ui.press({ key: 'choice:0' })
  expect(filled).toEqual(['Whole cents'])
})

test('a block that breaks the rules stays code', async ($, on) => {
  on('ui.render', () => ENGINE)
  const ui = await $.ui.mount({ ...REPLY, props: { text: '```flow\njust words\n```', isFirstOfReply: true } })
  expect(await ui.find({ type: 'Code' })).toBeDefined()
})

test('while Claude writes a block nothing half-made shows', async ($, on) => {
  on('ui.render', () => ENGINE)
  const block = { plugin: 'glance-replies', component: 'CodeBlock', requestId: 'c1', surface: 'terminal', viewport: REPLY.viewport } as const
  const open = await $.ui.mount({ ...block, props: { language: 'flow', source: 'Before: Tab A', isClosed: false } })
  expect(await open.find({ type: 'Text' })).toBeUndefined()
  const closed = await $.ui.mount({ ...block, requestId: 'c2', props: { language: 'flow', source: FLOW, isClosed: true } })
  expect(await closed.find({ type: 'Text', text: '✓ Both stay in' })).toBeDefined()
})
