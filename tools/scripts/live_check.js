// Live tối thiểu (GVHD 22/11 §1.5, B4): bắt đầu phát → người xem ở một trình duyệt
// khác nhận HLS → ngắt nguồn 15 s rồi phát lại → kết thúc buổi phát.
// Nguồn phát là ffmpeg trên VPS (thay OBS, cùng giao thức RTMP + khóa phát), chạy
// bằng image transcode-worker; người xem là Chrome không giao diện trên máy khác.
//
//   node bench/scripts/live_check.js <out-dir>
// Cần: ssh root@$VPS (mặc định 42.96.2.33), playwright-core (PW_CORE), Chrome.
const { chromium } = require(process.env.PW_CORE || 'playwright-core')
const { execSync } = require('child_process')
const fs = require('fs')
const path = require('path')

const VPS = process.env.VPS || '42.96.2.33'
const SITE = process.env.SITE || 'https://pipevid.quanh.top'
const out = process.argv[2]
fs.mkdirSync(out, { recursive: true })
const lines = []
const log = (s) => { const l = `[${new Date().toISOString().slice(11, 23)}] ${s}`; console.log(l); lines.push(l) }
let pass = 0, fail = 0
const check = (n, ok, d) => { ok ? pass++ : fail++; log(`  ${ok ? 'PASS' : 'FAIL'}  ${n}${d ? ` (${d})` : ''}`) }
// single quotes: $(…) must run on the VPS, not be expanded by the local shell
const ssh = (cmd) => execSync(`ssh -o BatchMode=yes root@${VPS} '${cmd.replace(/'/g, "'\\''")}'`, { encoding: 'utf8' }).trim()
const api = async (method, p, token, body) => {
  const r = await fetch(SITE + '/v1' + p, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined })
  let j = null; try { j = await r.json() } catch (_) {}
  return { status: r.status, json: j }
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const PUSH = 'livepush-check'
const startPush = (key) => ssh(`docker rm -f ${PUSH} >/dev/null 2>&1; docker run -d --name ${PUSH} --network host -v /opt/pipevid/bench/media:/m:ro --entrypoint /usr/local/bin/ffmpeg $(docker inspect -f '{{.Config.Image}}' pipevid-transcode-worker-1) -hide_banner -loglevel error -re -stream_loop -1 -i /m/test_1080p_30s.mp4 -c copy -f flv rtmp://127.0.0.1:1935/live/${key} >/dev/null && echo started`)
const stopPush = () => ssh(`docker rm -f ${PUSH} >/dev/null 2>&1; echo stopped`)

;(async () => {
  log(`== Live check against ${SITE} — ${new Date().toISOString()} ==`)
  const rid = Date.now()
  const email = `livecheck_${rid}@bench.test`
  await api('POST', '/auth/register', null, { username: `livecheck_${rid}`, email, password: 'password123' })
  const token = (await api('POST', '/auth/login', null, { email, password: 'password123' })).json.token
  const key = (await api('GET', '/studio/live/key', token)).json
  log(`streamer ${email}; livestream_id=${key.livestream_id}; RTMP ${key.server_url}/<khóa đã ẩn>`)

  log('-- 1. Bắt đầu phát (ffmpeg → rtmp://…:1935/live/<khóa>)')
  log(`   ${startPush(key.stream_key)}`)
  let live = false
  for (let i = 0; i < 30 && !live; i++) { await sleep(1000); live = (await api('GET', `/live/streams/${key.livestream_id}`)).json?.is_live === true }
  check('SRS gọi on_publish, backend đánh dấu kênh đang phát (is_live=true)', live)
  const listed = (await api('GET', '/live/streams?limit=50')).json
  check('kênh xuất hiện trong danh sách đang phát', JSON.stringify(listed || {}).includes(key.livestream_id))

  log('-- 2. Người xem mở phòng ở một trình duyệt khác (Chrome không giao diện, khách)')
  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', args: ['--autoplay-policy=no-user-gesture-required'] })
  const ctx = await browser.newContext({ viewport: { width: 1365, height: 900 } })
  const page = await ctx.newPage()
  const hlsReq = []
  page.on('request', (r) => { const u = r.url(); if (/\.(m3u8|ts)(\?|$)/.test(u)) hlsReq.push({ t: Date.now(), u: u.replace(SITE, '').replace(/\/live\/[^/]+?(-|\.)/, '/live/<khóa>$1') }) })
  await page.goto(`${SITE}/live/${key.livestream_id}`, { waitUntil: 'domcontentloaded' })
  const playing = async (ms) => {
    const t0 = await page.evaluate(() => { const v = document.querySelector('video'); if (v) { v.muted = true; v.play().catch(() => {}) } return v ? v.currentTime : -1 })
    await sleep(ms)
    const t1 = await page.evaluate(() => { const v = document.querySelector('video'); return v ? v.currentTime : -1 })
    return { t0, t1, adv: t1 - t0 }
  }
  await sleep(8000)
  let p = await playing(10000)
  await page.screenshot({ path: path.join(out, 'live_1_viewer_playing.png') })
  check('người xem nhận HLS live và video chạy (currentTime tăng trong 10 s)', p.adv > 5, `${p.t0.toFixed(1)} → ${p.t1.toFixed(1)} s`)
  check('trình duyệt tải playlist và segment live', hlsReq.some((r) => /\.ts/.test(r.u)), `${hlsReq.length} yêu cầu HLS`)

  log('-- 3. Ngắt nguồn phát 15 s rồi phát lại')
  log(`   ${stopPush()}`)
  await sleep(15000)
  const offAfter = (await api('GET', `/live/streams/${key.livestream_id}`)).json?.is_live
  log(`   sau 15 s ngắt: is_live=${offAfter}`)
  await page.screenshot({ path: path.join(out, 'live_2_viewer_source_down.png') })
  log(`   ${startPush(key.stream_key)}`)
  let back = false
  for (let i = 0; i < 30 && !back; i++) { await sleep(1000); back = (await api('GET', `/live/streams/${key.livestream_id}`)).json?.is_live === true }
  check('kết nối lại: backend nhận phiên phát mới (is_live=true)', back)
  await sleep(12000)
  p = await playing(10000)
  let recovered = p.adv > 5
  if (!recovered) { // the room may need a reload after the source restarts — record it honestly
    log('   phòng xem chưa tự chạy lại; tải lại trang')
    await page.reload({ waitUntil: 'domcontentloaded' }); await sleep(8000); p = await playing(10000)
    check('người xem xem tiếp được sau khi tải lại trang', p.adv > 5, `${p.t0.toFixed(1)} → ${p.t1.toFixed(1)} s`)
  } else check('người xem tự xem tiếp sau khi nguồn phát lại, không cần tải lại', true, `${p.t0.toFixed(1)} → ${p.t1.toFixed(1)} s`)
  await page.screenshot({ path: path.join(out, 'live_3_viewer_after_reconnect.png') })

  log('-- 4. Kết thúc buổi phát')
  const end = await api('POST', '/studio/live/end', token)
  log(`   POST /studio/live/end → ${end.status}`)
  log(`   ${stopPush()}`)
  await sleep(5000)
  check('kênh hết trạng thái đang phát', (await api('GET', `/live/streams/${key.livestream_id}`)).json?.is_live === false)
  const sessions = (await api('GET', `/live/streams/${key.livestream_id}/sessions`)).json
  const list = sessions?.data || sessions || []
  log(`   lịch sử buổi phát: ${JSON.stringify(list).slice(0, 400)}`)
  check('lịch sử buổi phát ghi nhận phiên đã kết thúc', Array.isArray(list) && list.length >= 1)
  await page.screenshot({ path: path.join(out, 'live_4_viewer_after_end.png') })
  log(`   log SRS/app (trích):`)
  for (const l of ssh(`docker logs --since 4m pipevid-app-1 2>&1 | grep -iE 'live/(auth|unpublish|dvr)|on_publish|unpublish|dvr' | tail -8 | cut -c1-220`).split('\n')) if (l) log(`     app| ${l.replace(/secret=[^ &"]+/g, 'secret=<ẩn>').replace(/sk_live_[0-9a-f-]+/g, '<khóa đã ẩn>')}`)
  for (const l of ssh(`docker logs --since 4m pipevid-srs-1 2>&1 | grep -iE 'publish|unpublish|dvr' | tail -6 | cut -c1-220`).split('\n')) if (l) log(`     srs| ${l.replace(/\/live\/[^ ?,]+/g, '/live/<khóa>').replace(/secret=[^ &"]+/g, 'secret=<ẩn>').replace(/sk_live_[0-9a-f-]+/g, '<khóa đã ẩn>')}`)
  fs.writeFileSync(path.join(out, 'live_hls_requests.json'), JSON.stringify(hlsReq.slice(0, 400), null, 1))
  await browser.close()
  log(`\n== Result: ${pass} passed, ${fail} failed ==`)
  fs.writeFileSync(path.join(out, 'live_check.log'), lines.join('\n') + '\n')
  process.exit(fail ? 1 : 0)
})().catch((e) => { console.error(e); try { stopPush() } catch (_) {} ; process.exit(2) })
