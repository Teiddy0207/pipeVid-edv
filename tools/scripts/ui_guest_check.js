// Kiểm tra giao diện (GVHD 22/11 §1.4, §1.6): khách mở các trang cần đăng nhập
// thì phải được đưa về /login, không thấy hồ sơ giả hay form tải lên; và
// trang không tràn ngang ở 390 / 756 / 1365 px.
//
//   node bench/scripts/ui_guest_check.js <base-url> <out-dir> <watch-video-id>
//
// Cần playwright-core (npm i playwright-core) và Google Chrome
// (CHROME=/usr/bin/google-chrome). Ghi ảnh chụp và ui_guest_check.log vào out-dir.
const { chromium } = require(process.env.PW_CORE || 'playwright-core')
const fs = require('fs')
const path = require('path')

const [base, out, watchId] = process.argv.slice(2)
if (!base || !out) { console.error('usage: ui_guest_check.js <base-url> <out-dir> [watch-video-id]'); process.exit(2) }
fs.mkdirSync(out, { recursive: true })
const logFile = path.join(out, 'ui_guest_check.log')
const lines = []
const log = (s) => { console.log(s); lines.push(s) }
let pass = 0, fail = 0
const check = (name, ok, detail) => { ok ? pass++ : fail++; log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? ` (${detail})` : ''}`) }

;(async () => {
  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/usr/bin/google-chrome', headless: true })
  log(`== UI guest check against ${base} — ${new Date().toISOString()} ==`)

  log('-- Khách mở trang cần đăng nhập')
  for (const p of ['/profile', '/upload', '/dashboard', '/videos', '/live']) {
    const ctx = await browser.newContext({ viewport: { width: 1365, height: 900 } })
    const page = await ctx.newPage()
    await page.goto(base + p, { waitUntil: 'domcontentloaded' })
    // What a guest sees right after the page renders, before any redirect.
    await page.waitForTimeout(600)
    const early = {
      fakeProfile: await page.getByText('Streamer Pro').count(),
      fileInput: await page.locator('input[type=file]').count(),
      streamKey: await page.getByText(/rtmp:\/\//i).count(),
    }
    await page.waitForTimeout(3500)
    const finalUrl = new URL(page.url())
    await page.screenshot({ path: path.join(out, `guest${p.replace(/\//g, '_')}.png`) })
    log(`   ${p}: ngay khi hiện: hồ sơ giả=${early.fakeProfile} ô chọn tệp=${early.fileInput} rtmp=${early.streamKey}; sau 4 s ở ${finalUrl.pathname}${finalUrl.search}`)
    check(`${p} → chuyển về /login`, finalUrl.pathname === '/login', finalUrl.pathname)
    check(`${p} không hiện hồ sơ giả "Streamer Pro"`, early.fakeProfile === 0)
    check(`${p} không hiện form tải lên / khóa phát cho khách`, early.fileInput === 0 && early.streamKey === 0)
    await ctx.close()
  }

  if (watchId) {
    log('-- Tràn ngang (scrollWidth so với độ rộng khung nhìn)')
    for (const [p, label] of [[`/watch/${watchId}`, 'watch'], ['/', 'home']]) {
      for (const w of [390, 756, 1365]) {
        const ctx = await browser.newContext({ viewport: { width: w, height: 900 } })
        const page = await ctx.newPage()
        await page.goto(base + p, { waitUntil: 'domcontentloaded' })
        await page.waitForTimeout(3000)
        const m = await page.evaluate(() => ({ sw: document.documentElement.scrollWidth, cw: document.documentElement.clientWidth }))
        await page.screenshot({ path: path.join(out, `${label}_${w}.png`) })
        check(`${label} ${w}px không tràn ngang`, m.sw <= m.cw, `scrollWidth=${m.sw} clientWidth=${m.cw}`)
        await ctx.close()
      }
    }
  }

  await browser.close()
  log(`\n== Result: ${pass} passed, ${fail} failed ==`)
  fs.writeFileSync(logFile, lines.join('\n') + '\n')
  process.exit(fail ? 1 : 0)
})().catch((e) => { console.error(e); process.exit(2) })
