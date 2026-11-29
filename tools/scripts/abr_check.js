// ABR ở chế độ "Tự động" (GVHD 22/11 §1.2, B4): phát video 120 s, bóp băng thông
// rồi trả lại; ghi mức chất lượng thật của từng segment tải về (v720p_/v480p_),
// thời điểm đổi mức và tổng thời gian khựng (sự kiện waiting → playing).
// Menu "Tự động" chỉ là nhãn; bằng chứng ABR là segment URL đổi theo băng thông.
//
//   node bench/scripts/abr_check.js <video-id> <out-dir>
const { chromium } = require(process.env.PW_CORE || 'playwright-core')
const fs = require('fs')
const path = require('path')

const SITE = process.env.SITE || 'https://pipevid.quanh.top'
const [vid, out] = process.argv.slice(2)
fs.mkdirSync(out, { recursive: true })
const lines = []
const t0 = Date.now()
const rel = () => ((Date.now() - t0) / 1000).toFixed(1).padStart(6)
const log = (s) => { const l = `[t=${rel()} s] ${s}`; console.log(l); lines.push(l) }
let pass = 0, fail = 0
const check = (n, ok, d) => { ok ? pass++ : fail++; log(`  ${ok ? 'PASS' : 'FAIL'}  ${n}${d ? ` (${d})` : ''}`) }
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

// [label, seconds, download kbit/s (0 = no limit), level expected once the phase settles]
// Default order throttles from the very first request: with ≤ 120 s clips hls.js buffers the
// whole video within seconds on a fast link (maxBufferSize 60 MB), so throttling mid-way
// (ABR_ORDER=full-first, run 1 on 25/11) leaves nothing to download and proves nothing.
const PHASES = process.env.ABR_ORDER === 'full-first'
  ? [['A băng thông đầy đủ', 25, 0, '720p'], ['B bóp còn 1.200 kbit/s', 50, 1200, '480p'], ['C trả lại đầy đủ', 40, 0, '720p']]
  : [['A bóp 1.200 kbit/s ngay từ khi mở trang', 45, 1200, '480p'], ['B trả lại băng thông đầy đủ', 40, 0, '720p']]
const netCond = (kbps) => kbps
  ? { offline: false, latency: 40, downloadThroughput: (kbps * 1000) / 8, uploadThroughput: 2_000_000 / 8 }
  : { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 }

;(async () => {
  log(`== ABR check, video ${vid}, ${SITE} — ${new Date().toISOString()} ==`)
  log(`   bitrate HLS: 720p ≈ 2.800 kbit/s, 480p ≈ 1.000 kbit/s (+ âm thanh)`)
  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', args: ['--autoplay-policy=no-user-gesture-required'] })
  const ctx = await browser.newContext({ viewport: { width: 1365, height: 900 } })
  const page = await ctx.newPage()
  const cdp = await ctx.newCDPSession(page)
  await cdp.send('Network.enable')
  const segs = []
  page.on('requestfinished', (r) => {
    const m = r.url().match(/\/v(720|480)p(?:_file)?(\d+)?\.(ts|m3u8)/)
    if (m) segs.push({ t: (Date.now() - t0) / 1000, level: m[1] + 'p', kind: m[3], n: m[2] ? Number(m[2]) : null })
  })
  await page.addInitScript(() => {
    window.__stalls = []; window.__w = null
    document.addEventListener('waiting', () => { window.__w = performance.now() }, true)
    document.addEventListener('playing', () => { if (window.__w !== null) { window.__stalls.push({ at: window.__w / 1000, ms: performance.now() - window.__w }); window.__w = null } }, true)
  })
  const playlists = {} // rendition playlist text, to check segment alignment
  page.on('response', async (r) => {
    const m = r.url().match(/\/v(720|480)p\.m3u8/)
    if (m && !playlists[m[1]]) { try { playlists[m[1]] = await r.text() } catch (_) {} }
  })
  await cdp.send('Network.emulateNetworkConditions', netCond(PHASES[0][2]))
  log(`   điều kiện mạng lúc mở trang: ${PHASES[0][2] ? PHASES[0][2] + ' kbit/s' : 'không giới hạn'}`)
  const tNav = Date.now()
  await page.goto(`${SITE}/watch/${vid}`, { waitUntil: 'domcontentloaded' })
  const tDom = Date.now()
  // first frame: poll until the <video> actually advances (muted play, as a user click would)
  let tFirst = null
  for (let i = 0; i < 300 && tFirst === null; i++) {
    const ct = await page.evaluate(() => { const v = document.querySelector('video'); if (!v) return -1; if (v.paused) { v.muted = true; v.play().catch(() => {}) } return v.currentTime })
    if (ct > 0) tFirst = Date.now()
    else await sleep(50)
  }
  log(`   mở trang → DOM sẵn sàng ${tDom - tNav} ms; mở trang → khung hình đầu tiên chạy (currentTime > 0) ${tFirst ? tFirst - tNav : 'không đo được'} ms`)
  await sleep(4000)
  const menu = await page.getByText('Tự động').count()
  log(`   chế độ chất lượng mặc định: ${menu ? 'có mục "Tự động" trên trình phát' : 'không thấy nhãn "Tự động"'}`)
  await page.evaluate(() => { const v = document.querySelector('video'); v.muted = true; return v.play() })

  const phaseStart = []
  for (const [label, secs, kbps] of PHASES) {
    await cdp.send('Network.emulateNetworkConditions', netCond(kbps))
    log(`-- pha ${label} trong ${secs} s`)
    const from = (Date.now() - t0) / 1000
    phaseStart.push(from)
    await sleep(secs * 1000)
    const ph = segs.filter((s) => s.kind === 'ts' && s.t >= from)
    const ct = await page.evaluate(() => document.querySelector('video').currentTime)
    log(`   segment tải trong pha: ${ph.map((s) => `${s.level}#${s.n}@${s.t.toFixed(0)}s`).join(' ') || '(không có)'}; vị trí phát ${ct.toFixed(1)} s`)
    await page.screenshot({ path: path.join(out, `abr_${label.split(' ')[0]}.png`) })
  }

  const ts = segs.filter((s) => s.kind === 'ts')
  const switches = []
  for (let i = 1; i < ts.length; i++) if (ts[i].level !== ts[i - 1].level) switches.push(`${ts[i - 1].level}→${ts[i].level} lúc ${ts[i].t.toFixed(1)} s (segment ${ts[i].n})`)
  const stalls = await page.evaluate(() => window.__stalls)
  const stallTotal = stalls.reduce((a, b) => a + b.ms, 0) / 1000
  log(`-- tổng hợp: ${ts.length} segment; số lần đổi mức ${switches.length}: ${switches.join('; ') || 'không'}`)
  log(`   khựng: ${stalls.length} lần, tổng ${stallTotal.toFixed(2)} s — ${stalls.map((x) => `${(x.ms / 1000).toFixed(2)} s lúc ${x.at.toFixed(1)} s kể từ mở trang`).join('; ')}`)
  PHASES.forEach(([label, secs, kbps, expect], k) => {
    const from = (k === 0 ? 0 : phaseStart[k]), to = phaseStart[k] + secs // run 2: an 8 s settle window missed a switch that took 1.6 s
    const inP = ts.filter((x) => x.t > from && x.t <= to)
    check(`pha ${label}: tải ${expect}`, inP.some((x) => x.level === expect), `${inP.filter((x) => x.level === expect).length}/${inP.length} segment ${expect}`)
  })
  // segment alignment: both renditions must cut at the same timestamps so a switch lands on a keyframe
  const durs = (txt) => (txt || '').split('\n').filter((l) => l.startsWith('#EXTINF:')).map((l) => parseFloat(l.slice(8)))
  const d7 = durs(playlists['720']), d4 = durs(playlists['480'])
  const same = d7.length > 0 && d7.length === d4.length && d7.every((d, i) => Math.abs(d - d4[i]) < 0.01)
  log(`   playlist 720p: ${d7.length} segment [${d7.slice(0, 4).join(', ')}…]; 480p: ${d4.length} segment [${d4.slice(0, 4).join(', ')}…]`)
  check('hai rendition cắt segment tại cùng thời điểm (căn keyframe)', same, `${d7.length}/${d4.length} segment`)
  const redact = (t) => (t || '').replace(/\?[^\s"]*/g, '?<đã ẩn>') // signed-URL tokens
  fs.writeFileSync(path.join(out, 'playlists.txt'), `--- v720p.m3u8\n${redact(playlists['720'])}\n--- v480p.m3u8\n${redact(playlists['480'])}`)
  fs.writeFileSync(path.join(out, 'abr_segments.json'), JSON.stringify(segs, null, 1))
  await browser.close()
  log(`\n== Result: ${pass} passed, ${fail} failed ==`)
  fs.writeFileSync(path.join(out, 'abr_check.log'), lines.join('\n') + '\n')
  process.exit(fail ? 1 : 0)
})().catch((e) => { console.error(e); process.exit(2) })
