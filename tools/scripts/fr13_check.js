// FR-13 Bài đăng (Bảng 2.1: "Đăng bài text/ảnh trên kênh, xem, thích và xóa bài") — kiểm thử
// qua API và giao diện thật trên https://pipevid.quanh.top (bổ sung 29/11/2026).
//
//   PW_CORE=<playwright-core> node bench/scripts/fr13_check.js <base-url> <out-dir> <image.png>
//
// Tạo 2 tài khoản fr13a_/fr13b_<run>@bench.test (dọn bằng cleanup_bench_data.sh).
const { chromium } = require(process.env.PW_CORE || 'playwright-core')
const fs = require('fs')
const path = require('path')

const [base, out, img] = process.argv.slice(2)
if (!base || !out || !img) { console.error('usage: fr13_check.js <base-url> <out-dir> <image.png>'); process.exit(2) }
fs.mkdirSync(out, { recursive: true })
const V1 = `${base}/v1`
const RUN = Date.now().toString(36)
const lines = []
const log = (s) => { console.log(s); lines.push(s) }
let pass = 0, fail = 0
const check = (name, expected, actual) => {
  const ok = String(expected) === String(actual); ok ? pass++ : fail++
  log(`  ${ok ? 'PASS' : 'FAIL'}  ${name} — mong đợi ${expected}, thực tế ${actual}`)
}
const save = () => fs.writeFileSync(path.join(out, 'fr13.log'), lines.join('\n') + '\n')
async function req(method, url, { token, body } = {}) {
  const h = {}; if (token) h.Authorization = `Bearer ${token}`; if (body !== undefined) h['Content-Type'] = 'application/json'
  const r = await fetch(url, { method, headers: h, body: body === undefined ? undefined : JSON.stringify(body) })
  let json = null; try { json = await r.json() } catch {}
  return { status: r.status, json }
}
async function account(prefix) {
  const email = `${prefix}_${RUN}@bench.test`, password = 'password123'
  const reg = await req('POST', `${V1}/auth/register`, { body: { username: `${prefix}_${RUN}`, email, password } })
  const login = await req('POST', `${V1}/auth/login`, { body: { email, password } })
  const token = login.json?.token || login.json?.access_token
  const prof = await req('GET', `${V1}/user/profile`, { token })
  return { token, id: prof.json?.id ?? prof.json?.data?.id, reg: reg.status }
}
const posts = async (uid, token) => (await req('GET', `${V1}/channels/${uid}/posts?limit=50`, { token })).json?.data ?? []

;(async () => {
  log(`== FR-13 Bài đăng against ${base} — run ${RUN} — ${new Date().toISOString()} ==`)
  const A = await account('fr13a'), B = await account('fr13b')
  check('đăng ký A, B → 201', '201,201', `${A.reg},${B.reg}`)

  log('-- Kiểm tra đầu vào và quyền (API)')
  check('P1 khách POST /posts → 401', 401, (await req('POST', `${V1}/posts`, { body: { content: 'guest' } })).status)
  check('P2 A đăng nội dung rỗng → 400', 400, (await req('POST', `${V1}/posts`, { token: A.token, body: { content: '' } })).status)
  check('P3 A đăng 2.001 ký tự → 400', 400, (await req('POST', `${V1}/posts`, { token: A.token, body: { content: 'x'.repeat(2001) } })).status)

  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', headless: true })
  const host = new URL(base).hostname
  const ctxFor = async (token) => {
    const c = await browser.newContext({ viewport: { width: 1365, height: 900 } })
    await c.addCookies([{ name: 'token', value: token, domain: host, path: '/', secure: true }]); return c
  }

  log('-- A đăng bài có ảnh từ giao diện (trang kênh của mình, tab Tường)')
  const text = `Bài kiểm thử FR-13 ${RUN}: PipeVid đăng bài văn bản kèm ảnh.`
  const ctxA = await ctxFor(A.token); const pa = await ctxA.newPage()
  await pa.goto(`${base}/channels/${A.id}`, { waitUntil: 'domcontentloaded' })
  const box = pa.getByPlaceholder(/Bạn đang nghĩ gì/)
  await box.waitFor({ timeout: 20000 })
  await box.fill(text)
  await pa.locator('input[type=file][accept="image/*"]').setInputFiles(img)
  await pa.getByAltText('Ảnh đính kèm').waitFor({ timeout: 30000 })
  await pa.getByRole('button', { name: /Đăng bài/ }).click()
  await pa.getByText(text).first().waitFor({ timeout: 20000 })
  await pa.waitForTimeout(1500)
  await pa.screenshot({ path: path.join(out, 'fr13_1_A_dang_bai.png') })
  let list = await posts(A.id)
  const post = list.find((p) => p.content === text)
  check('U1 bài xuất hiện trên tường A (giao diện) và trong GET /channels/:id/posts', true, !!post)
  check('U2 bài có ảnh (image_url) và ảnh tải được', 200, post?.image_url ? (await fetch(post.image_url)).status : 'none')
  check('U3 khách xem được bài (GET không token)', true, (await posts(A.id)).some((p) => p.id === post?.id))

  log('-- B thích / bỏ thích bài của A (giao diện)')
  const ctxB = await ctxFor(B.token); const pb = await ctxB.newPage()
  await pb.goto(`${base}/channels/${A.id}`, { waitUntil: 'domcontentloaded' })
  await pb.getByText(text).first().waitFor({ timeout: 20000 })
  await pb.getByRole('button', { name: 'Thích bài viết' }).first().click()
  await pb.waitForTimeout(1500)
  await pb.screenshot({ path: path.join(out, 'fr13_2_B_thich.png') })
  let pB = (await posts(A.id, B.token)).find((p) => p.id === post.id)
  check('L1 sau khi B thích: like_count = 1, is_liked (với B) = true', '1 true', `${pB?.like_count} ${pB?.is_liked}`)
  await pb.getByRole('button', { name: 'Bỏ thích bài viết' }).first().click()
  await pb.waitForTimeout(1500)
  pB = (await posts(A.id, B.token)).find((p) => p.id === post.id)
  check('L2 B bỏ thích: like_count = 0', 0, pB?.like_count)
  check('L3 B không thấy nút xoá trên bài của A', 0, await pb.getByRole('button', { name: 'Xoá bài viết' }).count())
  check('D1 B xoá bài của A qua API → 403', 403, (await req('DELETE', `${V1}/posts/${post.id}`, { token: B.token })).status)
  check('D2 khách xoá → 401', 401, (await req('DELETE', `${V1}/posts/${post.id}`)).status)

  log('-- A xoá bài của mình (giao diện)')
  pa.on('dialog', (d) => d.accept())
  await pa.reload({ waitUntil: 'domcontentloaded' })
  await pa.getByText(text).first().waitFor({ timeout: 20000 })
  await pa.getByRole('button', { name: 'Xoá bài viết' }).first().click()
  await pa.waitForTimeout(2500)
  await pa.screenshot({ path: path.join(out, 'fr13_3_A_xoa.png') })
  list = await posts(A.id)
  check('D3 sau khi A xoá: bài không còn trong danh sách', false, list.some((p) => p.id === post.id))
  check('D4 thích bài đã xoá → 404', 404, (await req('POST', `${V1}/posts/${post.id}/like`, { token: B.token })).status)
  await browser.close()

  log(`== Kết quả: ${pass} PASS / ${fail} FAIL — ${new Date().toISOString()} ==`)
  save(); process.exit(fail ? 1 : 0)
})().catch((e) => { log(`LỖI: ${e.stack || e}`); save(); process.exit(1) })
