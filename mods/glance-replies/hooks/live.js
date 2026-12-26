// The reply as it is written, for Hyperviz: Studio's local server gets the whole text so far (`POST /live`), one request at a
// time. A newer text replaces the one still waiting, so a slow Studio never holds the reply up and never falls behind.

const EVERY_MS = 120

let waiting = null
let sending = false
let last = 0

// `send(body)` posts. Called for every piece of the reply, with nothing when the piece says nothing new: what waits goes out once
// it is due (no timer: a hook's sleeps count against its time). A failed post is dropped, the transcript has the reply in the end.
export async function sendLive(send, body, now = Date.now()) {
  waiting = body ?? waiting
  if (waiting === null || sending || (now - last < EVERY_MS && !waiting.done)) return
  const next = waiting
  waiting = null
  sending = true
  last = now
  await send(next).catch(() => {})
  sending = false
  // The last words don't wait for a piece that never comes.
  if (waiting?.done) await sendLive(send, null, now)
}

// Of a tool call still being written: the argument that says what it is for, once that one is whole.
export function argumentOf(json) {
  const match = json.match(/"(file_path|notebook_path|command|description|pattern|url|query)"\s*:\s*("(?:[^"\\]|\\.)*")/)
  if (match === null) return null
  try {
    return { [match[1]]: JSON.parse(match[2]) }
  } catch {
    return null
  }
}
