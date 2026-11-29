// FR-12 (xem tiếp từ vị trí đã dừng) và NFR-05 (người dùng thường không gọi được
// API quản trị) — bổ sung theo góp ý GVHD 28/11/2026 (bảng truy vết còn thiếu ca).
// Chạy từ máy bất kỳ qua URL công khai (không cần docker/DB):
//
//   PW_CORE=<playwright-core> node bench/scripts/fr12_nfr05_check.js <base-url> <out-dir> <video-id>
//
// <video-id>: một video public đã chuyển mã xong (≥ 60 s). Tạo 2 tài khoản
// fr12a_/fr12b_<run>@bench.test (dọn bằng cleanup_bench_data.sh).
// Ghi fr12_nfr05.log + ảnh chụp trình phát vào out-dir.
const { chromium } = require(process.env.PW_CORE || 'playwright-core')
const fs = require('fs')
const path = require('path')

const [base, out, vid] = process.argv.slice(2)
if (!base || !out || !vid) { console.error('usage: fr12_nfr05_check.js <base-url> <out-dir> <video-id>'); process.exit(2) }
fs.mkdirSync(out, { recursive: true })
const V1 = `${base}/v1`
const RUN = Date.now().toString(36)
const lines = []
const log = (s) => { console.log(s); lines.push(s) }
let pass = 0, fail = 0
const check = (name, expected, actual) => {
  const ok = String(expected) === String(actual)
  ok ? pass++ : fail++
  log(`  ${ok ? 'PASS' : 'FAIL'}  ${name} — mong đợi ${expected}, thực tế ${actual}`)
}
const ts = () => new Date().toISOString()
async function req(method, url, { token, body, headers = {} } = {}) {
  const h = { ...headers }
  if (token) h.Authorization = `Bearer ${token}`
  if (body !== undefined) h['Content-Type'] = 'application/json'
  const r = await fetch(url, { method, headers: h, body: body === undefined ? undefined : JSON.stringify(body) })
  let json = null
  try { json = await r.json() } catch {}
  return { status: r.status, json }
}
async function account(prefix) {
  const email = `${prefix}_${RUN}@bench.test`, password = 'password123'
  const reg = await req('POST', `${V1}/auth/register`, { body: { username: `${prefix}_${RUN}`, email, password } })
  const login = await req('POST', `${V1}/auth/login`, { body: { email, password } })
  const token = login.json?.token || login.json?.access_token || login.json?.data?.token
  return { email, token, reg: reg.status }
}

;(async () => {
  log(`== FR-12 / NFR-05 check against ${base} — video ${vid} — run ${RUN} — ${ts()} ==`)
  const A = await account('fr12a'), B = await account('fr12b')
  check('đăng ký A, B → 201', '201,201', `${A.reg},${B.reg}`)

  // ------------------------------------------------------------------ NFR-05
  log('-- NFR-05 Kiểm soát truy cập API quản trị (/v1/admin/* chỉ nhận X-Internal-Token)')
  const adminCases = [
    ['N1 khách GET /admin/dashboard', 'GET', '/admin/dashboard', {}],
    ['N2 user thường GET /admin/users', 'GET', '/admin/users', { token: A.token }],
    ['N3 user thường GET /admin/workers', 'GET', '/admin/workers', { token: A.token }],
    ['N4 user thường POST /admin/videos/:id/ban', 'POST', `/admin/videos/${vid}/ban`, { token: A.token, body: { reason: 'nfr05' } }],
    ['N5 user thường POST /admin/users/:id/ban (khóa B)', 'POST', `/admin/users/00000000-0000-0000-0000-000000000000/ban`, { token: A.token, body: {} }],
    ['N6 user thường + X-Internal-Token giả', 'GET', '/admin/users', { token: A.token, headers: { 'X-Internal-Token': 'guess-123' } }],
  ]
  for (const [name, m, p, o] of adminCases) {
    const r = await req(m, V1 + p, o)
    check(`${name} → 401`, 401, r.status)
  }
  const v = await req('GET', `${V1}/videos/${vid}`)
  check('N7 video vẫn công khai sau N4 (không bị khóa)', '200 complete', `${v.status} ${v.json?.status ?? v.json?.data?.status}`)
  const pb = await req('GET', `${V1}/user/profile`, { token: B.token })
  check('N8 B vẫn dùng được tài khoản', 200, pb.status)

  // ------------------------------------------------------------------ FR-12
  log('-- FR-12 Lưu và khôi phục vị trí xem')
  const P = 47.5
  check('R1 khách PUT /videos/:id/progress → 401', 401, (await req('PUT', `${V1}/videos/${vid}/progress`, { body: { position_seconds: P, duration_seconds: 120 } })).status)
  check('R2 A lưu vị trí -5 s → 400', 400, (await req('PUT', `${V1}/videos/${vid}/progress`, { token: A.token, body: { position_seconds: -5, duration_seconds: 120 } })).status)
  const t0 = Date.now()
  check(`R3 A lưu vị trí ${P} s → 202`, 202, (await req('PUT', `${V1}/videos/${vid}/progress`, { token: A.token, body: { position_seconds: P, duration_seconds: 120 } })).status)
  let got = null
  for (let i = 0; i < 20; i++) { // ghi qua hàng đợi → đọc lại tối đa 10 s
    const g = await req('GET', `${V1}/videos/${vid}/progress`, { token: A.token })
    got = g.json?.position_seconds ?? g.json?.data?.position_seconds
    if (got === P) break
    await new Promise((r) => setTimeout(r, 500))
  }
  check('R4 A đọc lại vị trí', P, got)
  log(`   đọc lại được sau ${Date.now() - t0} ms`)
  const gb = await req('GET', `${V1}/videos/${vid}/progress`, { token: B.token })
  check('R5 B không thấy vị trí của A', 0, gb.json?.position_seconds ?? gb.json?.data?.position_seconds ?? 0)

  // Giao diện: A mở trang xem → trình phát tự tua đến ~47,5 s
  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', headless: true })
  const host = new URL(base).hostname
  const ctx = await browser.newContext({ viewport: { width: 1365, height: 900 } })
  await ctx.addCookies([{ name: 'token', value: A.token, domain: host, path: '/', secure: true }])
  await ctx.addInitScript((t) => { try { localStorage.setItem('token', t) } catch {} }, A.token)
  const page = await ctx.newPage()
  await page.goto(`${base}/watch/${vid}`, { waitUntil: 'domcontentloaded' })
  let ct = 0
  for (let i = 0; i < 40; i++) {
    ct = await page.evaluate(() => document.querySelector('video')?.currentTime ?? 0)
    if (ct >= P - 1) break
    await page.waitForTimeout(500)
  }
  await page.waitForTimeout(1500)
  await page.screenshot({ path: path.join(out, 'fr12_resume_A.png') })
  check(`R6 giao diện: A mở lại video, trình phát bắt đầu từ ≈${P} s`, true, ct >= P - 1 && ct <= P + 15)
  log(`   currentTime khi kiểm = ${ct.toFixed(2)} s`)

  const ctxB = await browser.newContext({ viewport: { width: 1365, height: 900 } })
  await ctxB.addCookies([{ name: 'token', value: B.token, domain: host, path: '/', secure: true }])
  const pageB = await ctxB.newPage()
  await pageB.goto(`${base}/watch/${vid}`, { waitUntil: 'domcontentloaded' })
  await pageB.waitForTimeout(6000)
  const ctB = await pageB.evaluate(() => document.querySelector('video')?.currentTime ?? 0)
  await pageB.screenshot({ path: path.join(out, 'fr12_start_B.png') })
  check('R7 giao diện: B mở cùng video, bắt đầu từ đầu (< 10 s)', true, ctB < 10)
  log(`   currentTime của B = ${ctB.toFixed(2)} s`)
  await browser.close()

  log(`== Kết quả: ${pass} PASS / ${fail} FAIL — ${ts()} ==`)
  fs.writeFileSync(path.join(out, 'fr12_nfr05.log'), lines.join('\n') + '\n')
  process.exit(fail ? 1 : 0)
})().catch((e) => { log(`LỖI: ${e.stack || e}`); fs.writeFileSync(path.join(out, 'fr12_nfr05.log'), lines.join('\n') + '\n'); process.exit(1) })
