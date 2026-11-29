# Giải thích kết quả kiểm thử ngày 23/11/2026 — VPS2

Tài liệu này giải thích từng log trong thư mục `bench/results/2026-11-23_vps2/`: mỗi bài kiểm tra cái gì, con số nghĩa là gì, lần đầu sai ở đâu, sửa gì và lần chạy lại cho kết quả ra sao. Mọi con số dưới đây lấy nguyên từ log; không có số nào được ước lượng thêm.

> Phạm vi: đây là các bài **kiểm thử chấp nhận và tiêm lỗi** (acceptance, fault injection) chạy trên hệ thống thật. Đợt **đo tải B1/B2** chính thức (3 lần mỗi cấu hình, 14:29–17:03 cùng ngày) được giải thích trong `GIAI_THICH_B1_B2_23_11_2026.md`; dữ liệu thô ở `bench-20261123/`.

## 1. Bối cảnh

| Mục | Giá trị |
|---|---|
| Máy | VPS mới 42.96.2.33 — 3 vCPU Xeon Platinum 8171M (KVM), RAM 5,8 GiB, swap 2 GiB, đĩa 40 GB, Ubuntu 24.04.5, kernel 6.8 (`00_machine.md`) |
| CPU nền trước khi chạy | `vmstat`: idle 95–99 %, steal (`st`) = 0 → máy rảnh, không bị VPS khác chiếm CPU |
| Hệ thống | stack production chạy trong Docker (không dừng), truy cập qua nginx công khai `https://pipevid.quanh.top` hoặc gọi thẳng backend `127.0.0.1:8080` trên VPS |
| Giới hạn | worker chuyển mã `cpus 2.0`, `cpu_shares 512`; dịch vụ khác không giới hạn |
| FFmpeg | 7.0.2 static trong image worker |
| Phiên bản **trước khi sửa** | backend 0.0.13, frontend 0.0.17, transcode-worker 0.0.1, view-sync 0.0.2 |
| Phiên bản **sau khi sửa** | backend 0.0.15 → 0.0.16 (`a2c78bd`), frontend 0.0.18 (`e288bad`), transcode-worker 0.0.2 (`5a98374`), view-sync 0.0.3 (`116769a`) |

Cách đọc log: mỗi dòng `PASS`/`FAIL` là một điều kiện được kiểm bằng cách đọc lại API, cơ sở dữ liệu, MinIO hoặc log dịch vụ — không chỉ nhìn mã HTTP. Dòng cuối `== Result: x passed, y failed ==` là tổng.

## 2. Bảng tổng hợp

| Mã | Bài kiểm tra | Lần đầu | Sau khi sửa | Lỗi thật tìm ra |
|---|---|---|---|---|
| A | Chấp nhận API qua nginx công khai | 43 PASS / **4 FAIL** | **51 / 0** | Video riêng tư vẫn tải thẳng được HLS; xóa video không xóa tệp |
| F1 | Upload → chuyển mã → phát được; webhook trùng | 29 / 0 | 29 / 0 | — (chạy lại để xác nhận bản sửa không làm hỏng) |
| F2 | Worker chết sau webhook, trước ACK | 8 / 5 (**lần chạy không hợp lệ**) | **14 / 0** | Không phải lỗi hệ thống — lỗi dàn dựng thí nghiệm |
| F3 | NATS ngừng hoạt động | dừng giữa chừng, 5 PASS / **6 FAIL** | **14 / 0** | Backend mất kết nối NATS vĩnh viễn |
| F4 | API chết giữa ghi DB và publish NATS | (chạy sau khi đã sửa) | **11 / 0** | Thêm `job_published_at` + vòng đối soát |
| F5/F6 | view-sync chết trước / sau commit | 16 / **1 FAIL** | **17 / 0** | Tổng lượt xem bị đếm đôi tạm thời |
| UI | Khách mở trang cần đăng nhập; tràn ngang | 12 / **9 FAIL** | **21 / 0** | Không chặn khách; tràn ngang ở 756 px |

Tổng cộng 6 lỗi thật được tìm ra và sửa trong ngày; mọi lần chạy lỗi đều giữ nguyên log.

## 3. A — Kiểm thử chấp nhận API (`A_api_acceptance.log`, `A2_api_acceptance_after_fix.log`)

Chạy từ bên ngoài, qua nginx công khai, với 2 tài khoản thật: A (chủ video) và B (người khác).

**Các nhóm kiểm tra:**
- **G1–G8:** khách không có token gọi 7 API cần đăng nhập và 1 lần dùng token giả → đều phải 401. Đạt cả hai lần.
- **TC-04, TC-05:** sửa hồ sơ và sở thích; kiểm cả API lẫn DB; chọn 7 thể loại (quá giới hạn 6) → 400.
- **Upload video 30 s:** confirm-upload → chờ `complete` → lấy `hls_url` và tải segment đầu. Lần A: confirm lúc 10:11:31, xong lúc 10:11:58 (≈ 27 s). Lần A2: 10:48:15 → 10:48:42 (≈ 27 s).
- **V1–V4 — chống đếm trùng lượt xem:**
  - V1: đổi vé ngay (< 10 s) → **425** (chưa đủ thời gian xem tối thiểu).
  - V2: sau 11 s → `recorded: true`, `total_views: 1`.
  - V3: dùng lại vé đã đổi → 400, không được tính.
  - V4: vé mới, cùng người, trong 60 s → `recorded: false`, tổng vẫn 1.
- **TC-24:** B sửa video của A → 403, DB không đổi.
- **U1–U2:** video không công khai (unlisted) không có trong danh sách, nhưng mở bằng link → 200.
- **P1–P8:** video riêng tư.
- **TC-25:** xóa video.
- **TC-03:** đăng xuất → refresh token cũ bị từ chối (401).

**4 lỗi ở lần đầu:**

| Kiểm tra | Mong đợi | Thực tế | Ý nghĩa |
|---|---|---|---|
| P4 | khách mở thẳng `master.m3u8` của video riêng tư → 403 | 200 | API ẩn metadata (P1–P3 đạt) nhưng tệp HLS nằm trong bucket đọc công khai, ai biết đường dẫn vẫn xem được |
| P5 | khách tải segment của video riêng tư → 403 | 200 | như trên |
| TC-25 (HLS) | sau khi xóa, HLS → 404 | 200 | xóa chỉ xóa dòng DB, tệp HLS vẫn còn trên MinIO |
| TC-25 (gốc) | sau khi xóa, tệp gốc → 404 | 200 | tệp video gốc cũng còn |

**Sửa:**
- Backend phát **link HLS có chữ ký và hạn dùng** (`/s/<token>/<hạn>/<id>/<tệp>`); nginx dùng `secure_link` để kiểm và chặn đường dẫn gốc `/hls-streams/`.
- Khi xóa video, backend xóa cả tệp HLS lẫn tệp gốc khỏi MinIO.

**Sau khi sửa (A2, 51/0):** có thêm các kiểm tra mới:
- P4–P5: đường dẫn gốc → 403.
- P6: link giả → bị chặn.
- P7: B không lấy được link mới (API 404).
- Sau khi xóa: link cũ, tệp HLS và tệp gốc đều → 404.

**Hai giới hạn được ghi nhận, không giấu:**
- **P8:** link đã cấp **trước** khi chuyển sang riêng tư vẫn dùng được đến khi hết hạn (17:00 cùng ngày). Đây là đánh đổi của link có chữ ký không trạng thái.
- **TC-03:** access token cũ vẫn gọi được API sau khi đăng xuất, đến khi hết hạn (JWT không trạng thái, `JWT_TOKEN_EXPIRY = 1h`). Refresh token thì bị thu hồi ngay.

## 4. F1 — Luồng chuyển mã đầu-cuối (`F1_e2e_transcode.log`, `F1b_e2e_transcode_after_fix.log`)

Gọi thẳng backend trên VPS, dùng clip 30 s 1080p.

- **Luồng chính:**
  - confirm lần hai vô hại;
  - đúng 1 job;
  - đầu ra **đúng 2 mức** 720p + 480p, không có 1080p;
  - mỗi webhook (`PROCESSING`, `COMPLETED`) được ghi đúng 1 lần;
  - thứ tự mốc thời gian `queued ≤ started ≤ completed`.
- **T2 (xác nhận → phát được):** 26,1 s trước khi sửa, 25,6 s sau khi sửa; thời gian chờ trong hàng đợi 0,0 s (chỉ 1 job). Đây là **một mẫu**, không phải p95.
- **Webhook trùng:** gửi lại `COMPLETED` → 200 nhưng không làm gì (duplicate no-op). 10 webhook giống hệt gửi đồng thời → **đúng 1 được áp dụng, 9 bị coi là trùng**, chỉ 1 dòng trong `processed_webhooks`.
- **Chuyển trạng thái ngược hoặc cũ:**
  - `FAILED` sau `COMPLETED` → bị từ chối (`invalid_transition`);
  - sự kiện của job khác → bị bỏ qua (`stale_job`);
  - khóa không khớp nội dung → 400.

Kết quả 29/0 cả hai lần. Mục đích chạy lại sau khi sửa: chứng minh các bản sửa (link ký, xóa media, NATS) không làm hỏng luồng chính.

## 5. F2 — Worker chết sau webhook, trước ACK (`F2_redelivery*.log`)

**Kịch bản:**
1. Dừng worker thường.
2. Chạy một worker bật `FAULT_EXIT_BEFORE_ACK`: worker này chuyển mã xong, gửi webhook `COMPLETED` rồi thoát (mã 3) **trước khi ACK** với NATS.
3. Khởi động lại worker thường; NATS phải giao lại job sau `AckWait` (60 s).

**Lần 10:52 — không hợp lệ, giữ log nhưng không dùng làm kết quả (8/5):** worker lỗi nhận phải một job **còn sót từ bài F1** (`45dfe16a…`, attempt 2), không phải job của bài này (`2363c54b…`). Vì vậy job của bài này được worker thường xử lý lần đầu (attempt 1), không có lần giao lại → 5 điều kiện về giao lại đều FAIL. Đây là lỗi dàn dựng thí nghiệm, không phải lỗi hệ thống. Script được sửa để kiểm "no earlier job is still queued or running" trước khi chạy.

**Lần 11:02 — hợp lệ (14/0):**

| Thời điểm | Sự kiện |
|---|---|
| 11:04:05.980 | worker lỗi nhận job `b4a62c02…` (attempt 1) |
| 11:04:23.076 | gửi webhook `COMPLETED` xong rồi thoát, chưa ACK |
| 11:04:23 | video đã `complete`, đã có 2 khóa webhook |
| 11:05:05.982 | NATS giao lại job cho worker thường (**attempt 2**), ≈ 43 s sau khi worker thường khởi động |
| 11:05:31.720 | worker chuyển mã lại, gửi `COMPLETED` → backend trả **duplicate no-op** |

Kết luận: giao lại **có xảy ra** (at-least-once), nhưng kết quả **không bị áp dụng hai lần**: vẫn đúng 2 khóa, `hls_url` không đổi, 1 dòng video. Cái giá là FFmpeg chạy lại một lần thừa (~26 s CPU).

## 6. F3 — NATS ngừng hoạt động (`F3_nats_outage.log`, `F3_app_nats.log`, `F3b_nats_outage_after_fix.log`)

Ba tình huống:
- **S1:** NATS tắt đúng lúc người dùng xác nhận upload.
- **S2:** NATS tắt khi worker đang chuyển mã clip 120 s.
- **S3:** khởi động lại NATS khi còn 4 job chờ trong stream.

**Lần đầu (backend 0.0.13) — lỗi nghiêm trọng:**
- S1: API trả **503** (đúng: không nhận job khi không xếp hàng được) nhưng phải **mất ≈ 137 s** mới trả (tắt NATS 10:14:26 → trả lời 10:16:43). Vì lệnh publish không có thời hạn, request bị treo.
- Sau khi bật lại NATS, script thử lại 60 lần, cả 60 lần đều 503. `F3_app_nats.log` cho thấy cùng một lỗi lặp mỗi giây: `publish: nats: connection closed`. Nghĩa là client NATS của backend **đã bỏ cuộc kết nối lại và không bao giờ kết nối lại**; mọi upload sau đó đều hỏng đến khi khởi động lại backend.
- S2, S3 vì thế cũng hỏng theo. Bài chạy bị dừng tay ở S3 lúc 10:30.

**Sửa (backend 0.0.15+, worker 0.0.2):**
- Kết nối lại NATS **vô hạn**.
- Publish có **thời hạn 5 s**.

**Sau khi sửa (14/0):**
- **S1:** 503 trả sau ≈ 5,5 s (10:54:19 → 10:54:24), video không bị kẹt ở trạng thái "đã xếp hàng". NATS bật lại sau 1 s → confirm **ngay lần thử đầu** được nhận → chuyển mã xong, đúng 1 job, 2 khóa webhook.
- **S2:** tắt NATS lúc worker đang chạy; video **vẫn hoàn tất** (xong sau 100 s) vì kết quả gửi về backend qua HTTP, không qua NATS. Bật lại NATS → job chưa ACK được giao lại nhưng không tạo bản ghi trùng.
- **S3:** khởi động lại NATS khi 1 job đang chạy và 3 job đang chờ → **cả 4 job đều xong**, khoảng 25 s mỗi job (10:59:09, 10:59:34, 10:59:59, 11:00:24), không job nào bị trùng. Job đã nằm trong JetStream sống sót qua lần khởi động lại.

## 7. F4 — Khe hở giữa ghi DB và publish NATS (`F4_enqueue_gap.log`, 11/0)

Confirm-upload gồm hai bước: ghi job vào DB (`MarkQueued`) rồi publish lên NATS. Nếu API chết giữa hai bước thì sao? Bài này dùng biến `TRANSCODE_ENQUEUE_FAULT` để cho API thoát đúng tại điểm đó.

- **A — chết sau khi ghi DB, trước khi publish:**
  - Client nhận HTTP 000 (mất kết nối). DB: video `processing`, có `job_id`, `published_at = NULL`, nghĩa là job chưa từng lên hàng đợi.
  - Client thử lại → 200 và **không tạo job thứ hai**.
  - **Vòng đối soát** mới của backend (quét mỗi 15 s, xử lý job quá 30 s chưa publish) tự publish lại; log ghi `republished 1 job(s) that were queued but never published`.
  - Video `complete` sau 57 s; worker nhận job **đúng 1 lần**.
- **B — chết sau khi publish, trước khi trả lời:**
  - Job đã lên NATS nhưng `published_at` vẫn NULL, vì API chết trước khi kịp ghi cột này.
  - Client thử lại → 200, không tạo job mới; video hoàn tất, worker nhận **đúng 1 lần**.
  - Vòng đối soát không publish lại vì worker đã bắt đầu (`started` có giá trị).

Vì sao trước đây có lỗi: không có cột `job_published_at` và không có vòng đối soát, nên ở trường hợp A video sẽ **kẹt `processing` mãi mãi**.

## 8. F5/F6 — view-sync chết giữa chừng (`F5F6_viewsync_crash_*.log`)

**Cách view-sync hoạt động:** lượt xem được cộng vào bộ đếm Redis. view-sync chuyển bộ đếm sang một "lô đang xử lý" (in-flight batch), cộng vào PostgreSQL trong một transaction, rồi xóa lô. Tổng hiển thị qua API = DB + bộ đếm Redis + lô đang xử lý.

Các cột trong log:
- `DB`: giá trị `videos.views`.
- `counter`: số lượt đang chờ trong Redis.
- `inflight`: số lượt trong lô đang xử lý.
- `API`: tổng người dùng thấy.
- `reference`: số chuẩn do script tự đếm.

**F5 — chết trước khi commit** (đạt cả hai lần):
- Gieo 100 lượt; view-sync thoát trước commit → DB vẫn 0, 100 lượt nằm trong lô đang xử lý, API vẫn 100 (không mất, không nhân đôi).
- Thêm 7 lượt trong lúc lô bị kẹt → API 107.
- Lần chạy kế tiếp: DB = 107, Redis sạch → mỗi lượt được cộng đúng một lần.

**F6 — chết sau khi commit, trước khi xóa lô:**
- **Trước khi sửa (16/1):** DB đã có 50 lượt (commit xong) nhưng lô 50 vẫn còn trong Redis, nên API cộng cả hai: **207 thay vì 157 → người dùng thấy lệch 50 lượt** trong khoảng thời gian đó. Sau lần chạy phục hồi, DB = 160 đúng (lô **không** bị cộng vào DB hai lần), nên đây là lỗi **hiển thị tạm thời**, không phải mất hay nhân đôi dữ liệu vĩnh viễn.
- **Sau khi sửa (backend 0.0.16, 17/0):** trong cùng khoảng thời gian đó API = 317 = số chuẩn (lệch 0). Backend nhận biết lô đã commit và không cộng lại nữa.

## 9. UI — Khách và bố cục (`ui_before/`, `ui_after/`)

Dùng trình duyệt tự động (Playwright) mở trang bằng tài khoản khách và chụp màn hình.

**Trước khi sửa (frontend 0.0.17, 12/9):**
- `/profile`, `/upload`, `/dashboard`, `/videos`, `/live` **không chuyển khách về `/login`**.
- `/profile` hiện **hồ sơ giả "Streamer Pro"**.
- `/upload` hiện ô chọn tệp, `/live` hiện form và thông tin RTMP cho khách. Dữ liệu thật vẫn được bảo vệ vì API trả 401 (bài A, G1–G8), nhưng giao diện gây hiểu nhầm.
- Trang xem video ở 756 px bị tràn ngang (`scrollWidth 771 > 756`).

**Sau khi sửa (frontend 0.0.18, 21/0):**
- Cả 5 trang chuyển về `/login?next=…`, không còn hồ sơ giả hay form.
- Không trang nào tràn ngang ở 390 / 756 / 1365 px.

Ảnh chụp trước và sau nằm trong `ui_before/` và `ui_after/`.

## 10. Con số nào được dùng trong báo cáo, và dùng thế nào

- **Dùng được:**
  - số PASS/FAIL trước và sau khi sửa;
  - các mốc thời gian phục hồi: NATS 5,5 s trả 503, job giao lại sau AckWait, đối soát 57 s, 4/4 job sống sót qua lần khởi động lại NATS;
  - kết quả chống trùng (10 webhook → 1 được áp dụng);
  - lệch lượt xem 50 → 0.
- **Không dùng làm số hiệu năng:** T2 25,6–27 s ở đây là **1 mẫu** mỗi lần, đo khi hệ thống đang phục vụ thật; p95 và thông lượng lấy từ đợt B1/B2.
- **Lần chạy lỗi được giữ:** `F2_redelivery_invalid_leftover_job.log` (dàn dựng sai) và `F3_nats_outage.log` (dừng tay). Báo cáo nêu rõ vì sao chúng không được tính.
- **Giới hạn còn lại cần nêu:** link HLS đã ký còn hiệu lực đến hạn sau khi chuyển sang riêng tư (P8); access token còn hiệu lực đến 1 h sau khi đăng xuất (TC-03); F2 làm FFmpeg chạy lại một lần thừa.

## 11. Câu hỏi có thể gặp khi bảo vệ

- **"Nếu worker chết giữa chừng thì sao?"** NATS giao lại job sau 60 s (attempt 2). Webhook lần hai bị coi là trùng nhờ khóa idempotency, nên không có bản ghi trùng. Bằng chứng: F2, 14/0.
- **"Nếu NATS sập?"** Upload mới nhận 503 trong khoảng 5 s, không bị treo; job đang chạy vẫn xong qua HTTP; job đã xếp hàng không mất. Lần đo đầu cho thấy backend cũ mất kết nối vĩnh viễn; đã sửa và đo lại. Bằng chứng: F3 / F3b.
- **"Nếu API chết sau khi ghi DB mà chưa publish?"** Vòng đối soát tự publish lại sau khoảng 30–60 s, worker nhận đúng 1 lần. Bằng chứng: F4.
- **"Lượt xem có bị mất hoặc nhân đôi khi view-sync chết?"** DB không mất và không cộng đôi trong cả hai trường hợp. Trước khi sửa có lệch hiển thị tạm thời 50 lượt ở F6; sau khi sửa lệch 0. Bằng chứng: F5/F6.
- **"Video riêng tư có thật sự riêng tư không?"** Có, sau khi sửa: đường dẫn gốc → 403, link giả bị chặn, người khác không lấy được link mới. Giới hạn: link đã cấp trước đó còn hiệu lực đến hạn.
