#!/usr/bin/env node
// Criterion V3: a counted view reaches a watching browser over WebSocket in
// ≤ 2 s. Opens GET /v1/ws/videos/:id/views like the watch page, records N
// views as N different viewers (distinct User-Agents), and measures
//   latency = time the frame arrives − frame.ts (server time of the INCR).
// Both clocks are this machine's, so no clock sync is involved.
//
// Usage: node bench/scripts/ws_view_latency.mjs <video_id> [views=5]
//        API=http://localhost:8080 node bench/scripts/ws_view_latency.mjs <id>
// Exits 1 if any latency exceeds 2000 ms or a view is not delivered.

const API = process.env.API || 'http://localhost:8080'
const [videoId, nArg] = process.argv.slice(2)
const N = Number(nArg || 5)
const LIMIT_MS = 2000
if (!videoId) {
  console.error('usage: ws_view_latency.mjs <video_id> [views]')
  process.exit(2)
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const post = async (path, body, ua) => {
  const res = await fetch(`${API}/v1${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'User-Agent': ua },
    body: body ? JSON.stringify(body) : undefined,
  })
  return { status: res.status, json: await res.json().catch(() => ({})) }
}

const frames = []
let waiter = null
const ws = new WebSocket(`${API.replace(/^http/, 'ws')}/v1/ws/videos/${videoId}/views`)
const DEBUG = !!process.env.DEBUG
ws.onmessage = (e) => {
  const frame = { ...JSON.parse(e.data), receivedAt: Date.now() }
  if (DEBUG) console.log(`    [debug] frame at ${frame.receivedAt}: ${e.data}`)
  frames.push(frame)
  waiter?.(frame)
}
await new Promise((resolve, reject) => {
  ws.onopen = resolve
  ws.onerror = () => reject(new Error('WebSocket connection failed (is the video public?)'))
})
while (frames.length === 0) await sleep(20)
console.log(`connected; current total_views = ${frames[0].total_views}`)

// Take all tickets first so the 10 s minimum watch time is waited only once.
const viewers = []
for (let i = 0; i < N; i++) {
  const ua = `ws-latency-viewer/${Date.now()}-${i}`
  const { status, json } = await post(`/videos/${videoId}/view-session`, null, ua)
  if (status !== 200) throw new Error(`view-session returned ${status}`)
  viewers.push({ ua, ticket: json.ticket, wait: json.min_watch_seconds })
}
await sleep((viewers[0].wait + 1) * 1000)

const latencies = []
let failed = false
for (const v of viewers) {
  const got = new Promise((resolve) => {
    waiter = (f) => resolve(f)
    setTimeout(() => resolve(null), 5000)
  })
  if (DEBUG) console.log(`    [debug] POST /views at ${Date.now()}`)
  const { json } = await post(`/videos/${videoId}/views`, { ticket: v.ticket }, v.ua)
  if (DEBUG) console.log(`    [debug] POST answered at ${Date.now()}: ${JSON.stringify(json)}`)
  if (!json.recorded) {
    console.log(`  view not recorded: ${JSON.stringify(json)}`)
    failed = true
    continue
  }
  let frame = await got
  while (frame && frame.total_views < json.total_views) {
    frame = await new Promise((resolve) => {
      waiter = resolve
      setTimeout(() => resolve(null), 5000)
    })
  }
  if (!frame) {
    console.log(`  total ${json.total_views} never arrived over WebSocket`)
    failed = true
    continue
  }
  const latency = frame.receivedAt - frame.ts
  latencies.push(latency)
  console.log(`  total_views=${frame.total_views}  latency=${latency} ms`)
  await sleep(300)
}
ws.close()

if (latencies.length) {
  const sorted = [...latencies].sort((a, b) => a - b)
  const p = (q) => sorted[Math.min(sorted.length - 1, Math.floor(q * sorted.length))]
  console.log(`V3 latency over ${sorted.length} views: min ${sorted[0]} ms, p50 ${p(0.5)} ms, max ${sorted.at(-1)} ms (limit ${LIMIT_MS} ms)`)
  if (sorted.at(-1) > LIMIT_MS) failed = true
}
process.exit(failed || latencies.length === 0 ? 1 : 0)
