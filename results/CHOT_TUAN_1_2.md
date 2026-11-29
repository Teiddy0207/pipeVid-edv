# Chốt tuần 1–2 — Cửa thoát ĐATN K64_2 (hạn 18/10/2026)

Sinh viên: Ngô Quang Anh · GVHD: ThS. Tạ Chí Hiếu · Đề tài: hệ thống streaming video microservices.

Cửa thoát tuần 2 yêu cầu: **video test ≤ 2 phút / 2 độ phân giải + 3 câu hỏi có số đo + k6 sẵn sàng**.
Văn bản này ghi từng mục, kèm số đo **sơ bộ** đã chạy thật (cấu hình máy: [MACHINE.md](MACHINE.md)).
Bảng đầy đủ của chương đánh giá (B1–B4, mọi mức tải) được chạy sau, xem mục 5.

## 1. Video test — đã chốt

| | Clip chính | Clip giới hạn trên |
|---|---|---|
| File | `bench/media/test_1080p_30s.mp4` | `bench/media/test_1080p_120s.mp4` |
| Độ dài | 30 s | **120 s (= trần ≤ 2 phút của đề cương)** |
| Nguồn | H.264 1920×1080, 30 fps, ~5 Mbps + AAC 128 kbps | như bên trái |
| Dung lượng | 19,3 MB | 77,2 MB |
| Dùng cho | các bảng tải (nhiều job) | 1–5 job, kiểm tra trần độ dài |

* Đầu ra: **đúng 2 độ phân giải 720p (2800k) + 480p (1000k)**, HLS segment 4 s. `e2e_transcode.sh` kiểm: có `RESOLUTION=1280x720` và `854x480`, không có 1080p — **29/29 PASS** trên clip 120 s.
* Một job đơn lẻ, máy rảnh: clip 120 s → T2 = **37,1 s**; clip 30 s → T2 ≈ **9,3 s** (nhanh hơn thời gian thật ~3 lần).
* Hạn chế cần ghi trong báo cáo: nội dung **tổng hợp** (`ffmpeg testsrc2` + nhiễu nhẹ), không phải cảnh quay thật.

## 2. Ba câu hỏi kỹ thuật có số đo

Ngưỡng 1 và 2 lấy nguyên từ đề cương/kế hoạch; ngưỡng 3 kế hoạch không ghi số, nên đề xuất bên dưới — **cần GVHD xác nhận**.
Mọi số bên dưới đo trên cùng một máy, cùng cấu hình; đây là mục tiêu, không phải cam kết — số nào không đạt thì báo số thật.

### Câu 1 — Tách transcode khỏi API có giúp p95 upload ≤ 500 ms ở 20 job không?

* Đo: 20 client upload clip 30 s rồi bấm `confirm-upload` **cùng một lúc**; p95 thời gian trả lời của `confirm-upload`. So queue (NATS, 1 worker) với biến thể **đồng bộ** (FFmpeg chạy trong request).
* Kết quả sơ bộ (20 job, 20/20 thành công ở cả hai):

| | confirm-upload p95 | T2 p95 (xác nhận → xem được) | Xong cả lô | Throughput |
|---|---:|---:|---:|---:|
| queue (NATS) | **35,7 ms** | 185,0 s | 194,7 s | 6,2 job/phút |
| đồng bộ | **183 969 ms** (≈ 184 s) | 183,9 s | 184,0 s | 6,5 job/phút |

* **Đạt ngưỡng** (35,7 ms ≪ 500 ms); biến thể đồng bộ chậm hơn ~5 000 lần.
* Cần nói đúng trong báo cáo: queue **không làm transcode nhanh hơn** (cùng CPU, throughput gần như bằng nhau, T2 bằng nhau) — lợi ích là **API không bị chặn** (và có retry/phục hồi, xem điểm hỏng NATS). Trước đây bảng ghi "async ≈ sync" vì biến thể sync cũ chạy FFmpeg trong goroutine rồi trả về ngay; đã sửa cho chặn thật.

### Câu 2 — Redis batch có lợi hơn ghi thẳng DB ở 1.000 req/s không?

* Đo: k6 `constant-arrival-rate` 1.000 req/s trong 30 s, mỗi request là **một người xem khác nhau với vé thật** (1 request = 1 view). Đối chiếu số k6 gửi với số hệ thống đếm.
* Kết quả sơ bộ (cùng video, `PG_POOL_MAX=10`, `BENCHMARK_MODE`):

| | Đạt được | p95 | p99 | Lỗi | Request bị bỏ (không gửi kịp) | Gửi / đếm | Mất đếm | DB đủ sau |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Redis INCR + batch (sync 2 phút) | **999,9 req/s** | **2,79 ms** | 5,91 ms | 0 | 0 | 30 001 / 30 001 | **0** | 78 s (≤ chu kỳ 2 phút) |
| UPDATE thẳng DB | **355,9 req/s** | **8 204 ms** | 8 249 ms | 0 | **16 398** | 13 603 / 13 603 | 0 | 0,4 s |

* **Đạt ngưỡng** với Redis. Ghi thẳng DB **không đạt 1.000 req/s** trên cấu hình này: mọi view cùng video xếp hàng chờ khoá của một dòng (hot row) nên chỉ ~356 req/s, độ trễ vài giây.
* Cái giá của Redis: **độ trễ ghi** — DB chỉ phản ánh đủ sau lần sync kế tiếp (ở đây 78 s, tối đa 120 s); tổng hiển thị cho người xem vẫn đúng ngay (DB + phần chờ trong Redis).
* Giới hạn của phép so sánh: một video duy nhất (kịch bản tệ nhất cho DB), pool 10 kết nối, máy dùng chung với bộ tạo tải. Cả hai biến thể dùng cùng cấu hình.

### Câu 3 — Độ trễ HLS có ở mức chấp nhận (giây) không?

* Định nghĩa đo: **T2** = từ lúc xác nhận upload đến lúc video xem được (mốc `queued_at → transcode_completed_at` trong DB); thêm thời gian tải playlist/segment từ object storage.
* Ngưỡng đề xuất (chờ GVHD): **T2 ≤ độ dài clip, tức transcode nhanh hơn thời gian thật** (1 job, máy rảnh). Không chọn ngưỡng sau khi thấy số: con số 1× độ dài clip là mốc tự nhiên "xử lý nhanh hơn thời gian thật".
* Kết quả sơ bộ: clip 120 s → T2 **37,1 s (0,31×)**; clip 30 s → **9,3 s (0,31×)** → đạt. Khi N job cùng lúc với 1 worker, T2 tăng tuyến tính theo hàng đợi (N = 10: p95 98 s; N = 30: p95 276 s) vì CPU là nút cổ chai — sẽ nêu trong phân tích.
* Tải HLS trên localhost (100 lần khởi động nguội, 2 rendition, 8 segment 4 s): master p95 1,4 ms, playlist p95 1,0 ms, segment TTFB p95 3,6 ms, khởi động nguội p95 4,9 ms. Đây là localhost (không có mạng), chỉ chứng minh storage không phải điểm nghẽn.

## 3. k6 sẵn sàng

| Script | Trạng thái | Đã chạy thử |
|---|---|---|
| `bench/k6/views.js` | Viết lại: tốc độ cố định, vé thật, người xem khác nhau, chỉ HTTP 200 là thành công (429/5xx tính là lỗi), báo `dropped_iterations` nếu bộ tạo tải không đủ sức | 100 req/s × 10 s: 1000/1000 ghi nhận; 1.000 req/s × 30 s ở 2 biến thể (mục 2) |
| `bench/k6/transcode.js` | Viết lại theo luồng thật upload-url → PUT → confirm → chờ xong | 3 job: 3/3, confirm p95 17 ms, T2 p95 28,5 s (khớp `pipebench`) |
| `bench/cmd/pipebench` | Công cụ chính cho B1/B3/B4 (đọc mốc thời gian DB, lấy mẫu CPU/RAM) | các bảng ở mục 2 |

Lệnh chạy: xem `bench/README.md`. Script cũ có hai lỗi làm số cũ không dùng được (đã sửa): `transcode.js` gọi API giả không upload file, và `views.js` gửi vé giả `bench` rồi coi cả HTTP 429 là "hợp lệ"; biến thể sync cũ không chặn request.

## 4. Tích ô trong "Định nghĩa hoàn thành"

| Ô | Được tích chưa |
|---|---|
| Video test ≤ 2 phút / 2 độ phân giải đã chốt | ✔ (mục 1) |
| Bảng p95 upload (tăng dần số job) có số thật | một phần — đã có 1/5/10/20/30 job (queue) và 20 job (sync); thiếu mức 50 và bảng sync đủ mức (mục 5) |
| So sánh queue vs đồng bộ có số thật | một phần — mới 20 job (và 2 job thử) |
| View counter Redis batch vs DB có số thật | một phần — mới mức 1.000 req/s; thiếu 100 và 500 |
| Idempotency + điểm hỏng NATS có log | chưa chạy lại bản log chính thức (`e2e_transcode.sh` 29/29 đã chạy; `nats_outage.sh` chưa chạy) |
| Cấu hình máy, TLTK, README, slide, video demo | cấu hình máy ✔ ([MACHINE.md](MACHINE.md)); README bench ✔; TLTK, slide, video demo: việc của sinh viên |

## 5. Còn lại (không chặn cửa thoát tuần 2)

* `run_b1.sh` đầy đủ: 1/5/10/20/30/50 job cho cả queue lẫn sync + clip 120 s (~50 phút).
* `run_b2.sh` mức 100 và 500 req/s.
* `run_b4.sh`: CPU/RAM với 1/2/3 worker.
* `nats_outage.sh`: NATS mất kết nối lúc xác nhận / lúc transcode / khi còn job trong queue.
* Chạy lại `idempotency_redelivery.sh` và lưu log vào `bench/results/`.
