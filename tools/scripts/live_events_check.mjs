#!/usr/bin/env node
// Live chat + hearts through the Redis Stream → live-agg → Postgres.
// Publishes a real RTMP stream (ffmpeg testsrc) so SRS opens a real live
// session, sends CHATS chat lines from USERS accounts and HEARTS hearts in
// parallel, then polls the session's aggregated totals until they match what
// the API accepted. Reports:
//   - error      = |stored − accepted| for hearts, chat lines and chatters
//   - converge   = time from the last accepted request until the stored
//                  totals match (≈ end-to-end lag of the stream pipeline)
//   - API p50/p95 latency of POST chat / heart
//
// Needs the backend with RATE_LIMIT_ENABLED=false (the per-user chat limit is
// 20 / 30 s) and at least one live-agg worker running.
//
// Usage: node bench/scripts/live_events_check.mjs [chats=300] [hearts=2000] [users=5]
//        API=http://localhost:8080 RTMP=rtmp://localhost:1935/live CONCURRENCY=20 …
// Exits 1 if any total differs or the totals don't converge within 60 s.

import { spawn } from 'node:child_process'

const API = process.env.API || 'http://localhost:8080'
const RTMP = process.env.RTMP || 'rtmp://localhost:1935/live'
const CONCURRENCY = Number(process.env.CONCURRENCY || 20)
const [chatsArg, heartsArg, usersArg] = process.argv.slice(2)
const CHATS = Number(chatsArg || 300)
const HEARTS = Number(heartsArg || 2000)
const USERS = Math.max(1, Number(usersArg || 5))
const CONVERGE_TIMEOUT_MS = Number(process.env.CONVERGE_TIMEOUT_MS || 60_000)

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const call = async (method, path, { token, body } = {}) => {
  const t = performance.now()
  const res = await fetch(`${API}/v1${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  })
  const json = await res.json().catch(() => ({}))
  return { status: res.status, json, ms: performance.now() - t }
}
const pct = (xs, p) => {
  if (!xs.length) return 0
  const s = [...xs].sort((a, b) => a - b)
  return s[Math.min(s.length - 1, Math.floor((p / 100) * s.length))]
}

async function account(i) {
  const email = `bench_live_${i}@bench.test` // @bench.test: removed by cleanup_bench_data.sh
  const password = 'bench-live-12345'
  await call('POST', '/auth/register', { body: { username: `bench_live_${i}`, email, password } })
  const { status, json } = await call('POST', '/auth/login', { body: { email, password } })
  if (status !== 200 || !json.token) throw new Error(`login ${email} failed: ${status}`)
  return json.token
}

async function pool(n, worker) {
  let next = 0
  await Promise.all(
    Array.from({ length: Math.min(CONCURRENCY, n) }, async () => {
      while (next < n) await worker(next++)
    }),
  )
}

const tokens = []
for (let i = 0; i < USERS; i++) tokens.push(await account(i))
const key = await call('GET', '/studio/live/key', { token: tokens[0] })
const { livestream_id: lsID, stream_key: streamKey } = key.json
if (!lsID || !streamKey) throw new Error(`stream key response missing ids: ${JSON.stringify(key.json)}`)

const currentSession = async () => {
  const { json } = await call('GET', `/live/streams/${lsID}/sessions?limit=1`)
  const s = json.data?.[0]
  return s && !s.ended_at ? s : null
}
const before = await currentSession()

console.log(`▶ publishing ${RTMP}/<key> (ffmpeg testsrc) …`)
const ffmpeg = spawn('ffmpeg', [
  '-hide_banner', '-loglevel', 'fatal', '-re',
  '-f', 'lavfi', '-i', 'testsrc=size=640x360:rate=25',
  '-f', 'lavfi', '-i', 'sine=frequency=440',
  '-c:v', 'libx264', '-preset', 'veryfast', '-tune', 'zerolatency', '-g', '50',
  '-c:a', 'aac', '-f', 'flv', `${RTMP}/${streamKey}`,
], { stdio: ['ignore', 'ignore', 'inherit'] })
const stopStream = () => { try { ffmpeg.kill('SIGINT') } catch {} }
process.on('exit', stopStream)

let session = null
for (let i = 0; i < 60 && !session; i++) {
  await sleep(500)
  const s = await currentSession()
  if (s && s.id !== before?.id) session = s
  else if (s && before && i > 10) session = s // reconnected inside the grace window
}
if (!session) throw new Error('stream never went live (is SRS up and the on_publish hook reaching the backend?)')
console.log(`  session ${session.id} live; baseline hearts=${session.hearts} chats=${session.chat_messages}`)
await sleep(1000)

const chatMs = [], heartMs = []
let chatOK = 0, heartOK = 0, chatFail = 0, heartFail = 0
const tStart = performance.now()
await Promise.all([
  pool(CHATS, async (i) => {
    const r = await call('POST', `/live/streams/${lsID}/chat`, {
      token: tokens[i % USERS], body: { text: `bench line ${i}` },
    })
    chatMs.push(r.ms)
    r.status === 200 ? chatOK++ : chatFail++
  }),
  pool(HEARTS, async (i) => {
    const r = await call('POST', `/live/streams/${lsID}/heart`, { token: tokens[i % USERS] })
    heartMs.push(r.ms)
    r.status === 200 ? heartOK++ : heartFail++
  }),
])
const tSent = performance.now()
console.log(`  sent in ${((tSent - tStart) / 1000).toFixed(1)} s: chats ${chatOK} ok / ${chatFail} rejected, hearts ${heartOK} ok / ${heartFail} rejected`)

const wantHearts = session.hearts + heartOK
const wantChats = session.chat_messages + chatOK
let stats = null, convergeMs = null
while (performance.now() - tSent < CONVERGE_TIMEOUT_MS) {
  const { json } = await call('GET', `/live/streams/${lsID}/sessions?limit=1`)
  stats = json.data?.find((s) => s.id === session.id) || stats
  if (stats && stats.hearts >= wantHearts && stats.chat_messages >= wantChats) {
    convergeMs = performance.now() - tSent
    break
  }
  await sleep(200)
}
const history = await call('GET', `/live/sessions/${session.id}/chat?limit=1`)
const storedLines = history.json.pagination?.total_items ?? -1
stopStream()

const rows = [
  ['hearts', wantHearts, stats?.hearts ?? 0],
  ['chat_messages', wantChats, stats?.chat_messages ?? 0],
  ['chat rows (history API)', wantChats, storedLines],
  ['unique_chatters ≥', Math.min(USERS, chatOK ? USERS : 0), stats?.unique_chatters ?? 0],
]
console.log('\n  metric                     expected   stored   error')
let bad = false
for (const [name, want, got] of rows) {
  const err = name.endsWith('≥') ? Math.max(0, want - got) : got - want
  if (err !== 0) bad = true
  console.log(`  ${name.padEnd(26)} ${String(want).padStart(8)} ${String(got).padStart(8)} ${String(err).padStart(7)}`)
}
console.log(`\n  converge after last request: ${convergeMs == null ? 'TIMEOUT' : `${Math.round(convergeMs)} ms`}`)
console.log(`  POST chat  p50 ${pct(chatMs, 50).toFixed(1)} ms  p95 ${pct(chatMs, 95).toFixed(1)} ms`)
console.log(`  POST heart p50 ${pct(heartMs, 50).toFixed(1)} ms  p95 ${pct(heartMs, 95).toFixed(1)} ms`)
console.log(JSON.stringify({
  chats: CHATS, hearts: HEARTS, users: USERS, concurrency: CONCURRENCY,
  accepted: { chats: chatOK, hearts: heartOK }, stored: stats, stored_chat_rows: storedLines,
  converge_ms: convergeMs && Math.round(convergeMs),
  chat_p50: +pct(chatMs, 50).toFixed(1), chat_p95: +pct(chatMs, 95).toFixed(1),
  heart_p50: +pct(heartMs, 50).toFixed(1), heart_p95: +pct(heartMs, 95).toFixed(1),
}))
process.exit(bad || convergeMs == null ? 1 : 0)
