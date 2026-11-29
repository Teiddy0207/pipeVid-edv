# Cấu hình máy đo

Cấu hình dưới đây là của **máy cá nhân** (laptop), không phải server. Nó áp dụng cho các số đo lịch sử: báo cáo tháng 10/2026 đã rút khỏi kết luận (`prelim/BENCHMARK_RESULTS_2026-10_laptop.md`) và đợt đo live events 21/10/2026 (`LIVE_EVENTS_21_10_2026.md`). Số đo chính thức của đồ án lấy từ VPS, xem `MACHINE_VPS.md`.

| Thành phần | Giá trị |
|---|---|
| CPU | Intel Core i7-10510U (Comet Lake-U), 4 nhân / 8 luồng, 1,8 GHz cơ bản, turbo tới 4,9 GHz, L3 8 MiB, TDP khoảng 15 W |
| Governor CPU | `powersave` (không ép xung cố định; tần số dao động theo tải/nhiệt) |
| RAM | 14 GiB |
| GPU | Không dùng GPU để encode (chỉ có Intel UHD Graphics tích hợp). FFmpeg encode bằng CPU (`libx264`, preset `veryfast`) |
| Ổ đĩa | SSD (`/dev/sda2`) |
| Hệ điều hành | Ubuntu 26.04 LTS, kernel 7.0.0-38-generic |
| Docker | 29.6.1 — chạy `db` (PostgreSQL 18.4), `nats` (2.14, JetStream), `redis` (7), `minio` |
| Backend / worker | Go 1.26.0, chạy trực tiếp trên máy (không trong container), `PG_POOL_MAX=10` |
| FFmpeg | 8.0.1 (bản hệ thống) |
| k6 | v0.56.0 |

Điều kiện đo:

* Máy dùng chung cho cả bộ tạo tải và hệ thống được đo, nên số tuyệt đối thấp hơn so với server riêng; so sánh **giữa các biến thể** (queue/sync, Redis/DB) vẫn công bằng vì cùng một máy, cùng cấu hình.
* Trên máy còn một số container của dự án khác đang chạy/khởi động lại liên tục. Trước mỗi lần đo, `pipebench` ghi lại CPU nền (`idle_cpu_pct`, thường 10–20 %) để biết nhiễu.
* Video test: `bench/media/test_1080p_30s.mp4` (30 s) và `bench/media/test_1080p_120s.mp4` (120 s, tối đa theo đề cương): H.264 1920×1080, 30 fps, khoảng 5 Mbps, AAC 128 kbps. Nội dung **tổng hợp** (`ffmpeg testsrc2` + nhiễu nhẹ + sine), không phải cảnh quay thật; tốc độ encode với cảnh thật có thể khác.
* Đầu ra transcode: HLS 2 rendition (720p 2800k, 480p 1000k), segment 4 s.
