import { expect, test } from 'claude-code/testing'
import { argumentOf, sendLive } from '../hooks/live.js'

test('the newest words replace the ones that wait, and the last ones always go', async () => {
  const sent: string[] = []
  let let_go = () => {}
  const send = async (body: { text: string }) => {
    sent.push(body.text)
    await new Promise<void>((resolve) => (let_go = resolve))
  }
  const say = (text: string, at: number, done = false) => void sendLive(send, { text, done }, at)
  say('a', 1000)
  say('ab', 1010)
  say('abc', 1300)
  let_go()
  await Promise.resolve().then(() => {})
  await Promise.resolve()
  void sendLive(send, null, 1400)
  say('abcd', 1410, true)
  let_go()
  for (let i = 0; i < 5; i++) await Promise.resolve()
  expect(sent).toEqual(['a', 'abc', 'abcd'])
})

test('a call says what it is for as soon as that argument is whole', () => {
  expect(argumentOf('{"replace_all":false,"file_path":"/p/a')).toBeNull()
  expect(argumentOf('{"file_path":"/p/a \\"b\\".ts","old_string":"x')).toEqual({ file_path: '/p/a "b".ts' })
})
