// Quay video demo luồng chính (GVHD 22/11 §4.2, bước 2–3) trên hệ thống đang chạy:
//   A (nhà sáng tạo): đăng nhập → tải video → chờ chuyển mã trong Studio → mở trang xem,
//     phát, đổi 480p rồi "Tự động";
//   B (khách, trình duyệt khác): mở cùng video và thấy lượt xem tăng khi A xem đủ 10 s.
// Mỗi trình duyệt ghi một tệp .webm (Playwright recordVideo), không có tiếng.
//
//   node bench/scripts/demo_record.js <video-file> <out-dir>
const { chromium } = require(process.env.PW_CORE || 'playwright-core')
const fs = require('fs')
const path = require('path')

const SITE = process.env.SITE || 'https://pipevid.quanh.top'
const [file, out] = process.argv.slice(2)
fs.mkdirSync(out, { recursive: true })
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const log = (s) => console.log(`[${new Date().toISOString().slice(11, 19)}] ${s}`)
const api = async (method, p, token, body) => {
  const r = await fetch(SITE + '/v1' + p, { method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined })
  return r.json().catch(() => null)
}
const VIEW = { width: 1280, height: 720 }

;(async () => {
  const rid = Date.now()
  const email = `demo_${rid}@bench.test`, password = 'password123'
  await api('POST', '/auth/register', null, { username: `kenh_demo_${String(rid).slice(-5)}`, email, password })
  log(`tài khoản demo ${email}`)

  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', args: ['--autoplay-policy=no-user-gesture-required'] })
  const A = await browser.newContext({ viewport: VIEW, recordVideo: { dir: out, size: VIEW } })
  const a = await A.newPage()

  log('A: đăng nhập')
  await a.goto(`${SITE}/login`)
  await a.getByPlaceholder('you@example.com').fill(email)
  await sleep(400)
  await a.getByPlaceholder('••••••••').fill(password)
  await sleep(400)
  await a.locator('button[type=submit]').click()
  await a.waitForURL((u) => !u.pathname.startsWith('/login'), { timeout: 20000 })
  await sleep(2500)

  log('A: tải video lên')
  await a.goto(`${SITE}/upload`)
  await sleep(1500)
  await a.locator('input[type=file][accept="video/*"]').setInputFiles(file)
  await sleep(1500)
  await a.getByPlaceholder('Đặt một tiêu đề thu hút cho video của bạn...').fill('Demo PipeVid: video thử 30 giây')
  await a.getByPlaceholder('Cho người xem biết video của bạn nói về điều gì...').fill('Video thử tổng hợp 1080p, chuyển mã HLS 720p và 480p.')
  await sleep(1000)
  await a.getByRole('button', { name: /Đăng video/ }).click()
  const token = await a.evaluate(() => localStorage.getItem('token'))
  let vid = null
  for (let i = 0; i < 120 && !vid; i++) {
    await sleep(1000)
    const list = await api('GET', '/studio/videos', token)
    const v = (list?.data || list || []).find?.((x) => x.title?.startsWith('Demo PipeVid'))
    if (v) vid = v.id
  }
  log(`A: video ${vid}; mở Thư viện Studio để thấy trạng thái chuyển mã`)
  await a.goto(`${SITE}/videos`)
  for (let i = 0; i < 180; i++) {
    const v = await api('GET', `/videos/${vid}`, token)
    if (v?.status === 'complete') break
    await sleep(1000)
  }
  await sleep(3000)
  log('A: chuyển mã xong')

  log('B: khách mở cùng video ở trình duyệt khác')
  const B = await browser.newContext({ viewport: VIEW, recordVideo: { dir: out, size: VIEW } })
  const b = await B.newPage()
  await b.goto(`${SITE}/watch/${vid}`)
  await sleep(3000)

  log('A: mở trang xem và phát')
  await a.goto(`${SITE}/watch/${vid}`)
  await sleep(2500)
  await a.evaluate(() => { const v = document.querySelector('video'); v.muted = true; return v.play() })
  await sleep(6000)
  log('A: chọn 480p')
  await a.locator('.pv-quality-btn').click().catch(() => {})
  await sleep(800)
  await a.getByText('480p', { exact: true }).last().click().catch(() => log('  (không bấm được 480p)'))
  await sleep(6000)
  log('A: chọn Tự động')
  await a.locator('.pv-quality-btn').click().catch(() => {})
  await sleep(800)
  await a.getByText('Tự động', { exact: true }).last().click().catch(() => log('  (không bấm được Tự động)'))
  await sleep(8000) // A has now watched > 10 s → the view is recorded and pushed over WebSocket
  log('B: chờ lượt xem cập nhật')
  await sleep(6000)
  await b.screenshot({ path: path.join(out, 'demo_B_view_count.png') })
  await a.screenshot({ path: path.join(out, 'demo_A_watch.png') })

  const va = await a.video().path(), vb = await b.video().path()
  await A.close(); await B.close(); await browser.close()
  fs.renameSync(va, path.join(out, 'demo_A_nha_sang_tao.webm'))
  fs.renameSync(vb, path.join(out, 'demo_B_khach_luot_xem.webm'))
  log(`xong: ${out}/demo_A_nha_sang_tao.webm, demo_B_khach_luot_xem.webm; video ${vid}`)
  fs.writeFileSync(path.join(out, 'demo_video_id.txt'), String(vid))
})().catch((e) => { console.error(e); process.exit(2) })
