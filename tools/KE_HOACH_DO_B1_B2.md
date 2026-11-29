# Kế hoạch đo B1/B2 (chốt trước khi chạy) — PipeVid

Ngô Quang Anh, 64KTPM2 — lập ngày 23/11/2026 theo nhận xét của GVHD ngày 22/11/2026 (mục 4.1). Mọi tham số dưới đây được giữ cố định trong suốt đợt đo; thay đổi nào cũng được ghi lại và đo lại từ đầu.

## 1. Môi trường cố định

| Thành phần | Giá trị |
|---|---|
| Máy chủ | VPS 3 vCPU Intel Xeon Platinum 8171M 2,6 GHz (KVM), RAM 5,8 GiB, swap 2 GiB, đĩa 40 GB, Ubuntu 24.04.5, kernel 6.8 — cùng cấu hình với lần đo 03/11 |
| Container | Docker 29.10, Compose v5.8; worker chuyển mã giới hạn `cpus: 2.0`, `cpu_shares: 512`; các dịch vụ khác không giới hạn |
| Phiên bản | backend `0.0.16` (tag `v0.0.16`, commit `a2c78bd`), transcode-worker `0.0.2` (`5a98374`), view-sync `0.0.3` (`116769a`); digest ghi tại `bench/results/2026-11-23_vps2/00_machine.md` |
| FFmpeg | 7.0.2 static (trong image worker), libx264 preset `veryfast`, AAC |
| Đầu ra | đúng 2 mức HLS 720p và 480p |
| Video thử | `test_1080p_30s.mp4` (sha256 `2018c755…69c4`) và `test_1080p_120s.mp4` (sha256 `9bc6ec38…b8f5`), sinh bằng `ffmpeg testsrc2` 1080p/30 fps + sine AAC; clip ≤ 120 s |
| Bộ tạo tải | k6 v0.56.0 và `pipebench`. Ưu tiên chạy trên một máy riêng cùng datacenter; nếu chạy chung VPS thì ghi rõ là hạn chế (tranh CPU với hệ thống) |
| Trạng thái | Dừng truy cập công khai trong lúc đo; ghi CPU nền (`vmstat`, cột `st`) trước mỗi lần chạy |

Mỗi cấu hình chạy **3 lần độc lập**: trước mỗi lần xóa dữ liệu đo, khởi động lại stack và chờ CPU nền ổn định. Ba lần dùng để thấy độ dao động; không gộp ba con số thành một p95. Lần chạy lỗi được giữ lại cùng log.

## 2. B1 — Hàng đợi so với xử lý đồng bộ

**Biến duy nhất thay đổi:** cách xử lý sau khi tệp đã nằm trong kho đối tượng.
- *Hàng đợi:* API ghi job, publish NATS rồi trả lời; worker chuyển mã ở nền.
- *Đồng bộ:* cùng image backend với `TRANSCODE_MODE=sync`, chạy FFmpeg ngay trong request confirm-upload và chỉ trả lời khi xong. Image đồng bộ (`pipevid-backend-sync:0.0.16`, `bench/Dockerfile.backend-sync`) gồm đúng binary backend 0.0.16 và cùng FFmpeg 7.0.2 static như worker, giới hạn `cpus 2.0`, `cpu_shares 512` giống worker. Client đặt thời gian chờ 45 phút; request quá hạn được ghi là lỗi hết thời gian chờ. (Trong thực tế nginx sẽ cắt request sau 60 s; phép đo gọi thẳng backend để thấy thời gian thật.)

**Mức tải bắt buộc:** 1, 5, 20 job xác nhận đồng thời, 1 worker. (10/30/50 job chỉ đo thêm nếu máy chịu được.)

**"p95 confirm-upload ≤ 500 ms"** chỉ đo thời gian API xử lý confirm-upload (kiểm tra và giao job), khi tệp đã PUT xong vào kho. Không tính thời gian PUT video và không tính thời gian chuyển mã. Vì mỗi lô chỉ có 1/5/20 mẫu, đo thêm một chuỗi riêng **N = 200 lần confirm-upload** (40 lô × 5 request đồng thời) để báo p50/p95 có ý nghĩa; mọi bảng đều ghi N. Chuỗi này dùng clip 2 s (cùng định dạng 1080p) để 200 job chuyển mã kịp chạy xong: ở chế độ hàng đợi, thời gian confirm-upload không phụ thuộc độ dài clip vì API không chờ FFmpeg.

**Tách mốc thời gian theo `job_id`** (ghép log API, cột DB và log worker):

| Mốc | Nguồn |
|---|---|
| API nhận confirm | log truy cập backend |
| Job được NATS lưu | `videos.job_published_at` (cột mới, migration 20261123000001) |
| Worker nhận job | log worker `Received transcode job` |
| FFmpeg bắt đầu / kết thúc | log worker, `transcode_started_at` |
| HLS sẵn sàng | webhook COMPLETED được áp dụng (`transcode_completed_at`) |
| Khung hình đầu phát được | `pipebench hls`: tải master → playlist → segment đầu và giải mã |

**Kết quả báo cáo:** số request mỗi job; p50/p95 confirm-upload; thời gian chờ trong hàng đợi; thời gian chuyển mã; tổng thời gian hoàn tất; số job thành công/thất bại/hết thời gian chờ; job/phút; CPU và RAM **theo container** (API, worker, PostgreSQL, NATS, MinIO) lấy mẫu mỗi giây bằng `docker stats`. Phần phân tích nêu rõ phương án nhanh hơn ở API phải đánh đổi gì.

## 3. B2 — Đếm lượt xem: Redis + ghi lô so với ghi thẳng PostgreSQL

**Biến duy nhất thay đổi:** `VIEW_COUNTER_MODE` (mặc định Redis + view-sync; `direct_db` = mỗi lượt là một `UPDATE videos SET views = views + 1` nguyên tử). Cả hai dùng **cùng chính sách vé và chống trùng**, không bật `BENCHMARK_MODE`:
- người xem là **tài khoản đã đăng nhập** (giới hạn 10 lượt/IP/giờ chỉ áp cho khách nên không ảnh hưởng); 600 tài khoản và 50 video được tạo sẵn trước khi đo;
- vé lấy qua `POST /videos/:id/view-session`, mỗi vé được giữ ít nhất 11 s rồi mới đổi (tôn trọng ngưỡng 10 s);
- chỉ tắt giới hạn tần suất HTTP của API (`RATE_LIMIT_ENABLED=false`) để bộ tạo tải không bị chặn; quy tắc vé, chống trùng 60 s và đếm lượt giữ nguyên.

**Hai bộ dữ liệu tách riêng:**
1. *Lượt hợp lệ mới:* mỗi request là một cặp (tài khoản, video) chưa xem trong 60 s → mọi request được chấp nhận đều phải được đếm.
2. *Lượt trùng:* mỗi cặp gửi lại 5 lần trong 60 s → chỉ lần đầu được đếm; kiểm tra số lần bị chặn.

**Mức tải:** 100 / 500 / 1.000 request/giây, mỗi mức 30 s, tốc độ cố định (k6 `constant-arrival-rate`).

**Số chuẩn độc lập:** danh sách cặp (tài khoản, video) hợp lệ do script sinh ra và nhật ký phía client các request được trả `recorded: true`; không đọc lại bộ đếm đang bị kiểm. Sau lượt cuối chờ đủ 2 chu kỳ view-sync (≥ 4 phút) rồi mới so với `videos.views`.

**Kết quả báo cáo:** tải đặt và tải đạt; thời lượng; p95; lỗi; dropped iterations; số lượt hợp lệ theo số chuẩn; tổng cuối trong PostgreSQL sau khi đồng bộ; sai số tuyệt đối và tương đối = |cuối − chuẩn| / chuẩn. Với Redis, ghi riêng "lệch tạm thời" (trước khi đồng bộ) và "mất vĩnh viễn" (sau khi đồng bộ). Tổng số request không được dùng làm số lượt xem thật.

## 4. Quy tắc

- p95 ≤ 500 ms và 1.000 request/giây là **chỉ tiêu đặt ra, không phải cam kết**. Không đạt thì báo số thật và phân tích nguyên nhân (CPU, khóa dòng, bộ tạo tải); không chỉnh kịch bản để đạt.
- Không gộp các mức tải vào một p95 chung. p95 tính theo nearest-rank và luôn đi kèm N.
- Dữ liệu thô (`*.jsonl`, JSON của k6, `docker stats`), log và script được nộp cùng bảng tổng hợp; lần chạy lỗi và lần chạy lại sau khi sửa đều được giữ.

## 5. Việc cần làm trước khi đo

1. ✅ `bench/scripts/run_b1b2_docker.sh`: chạy trên stack Docker (backend đo riêng cùng image, cổng riêng, tắt giới hạn tần suất HTTP); lấy mẫu `docker stats` mỗi giây.
2. ✅ `pipebench authtickets` + `bench/k6/views_auth.js`: 700 tài khoản, 50 video, vé thật giữ ≥ 11 s; không dùng `BENCHMARK_MODE`.
3. ✅ `pipebench transcode` ghi mẫu thô confirm-upload và mã video; bảng mốc thời gian theo `job_id` xuất từ DB (`b1_jobs_timeline.csv`).
4. ✅ Chạy thử 23/11/2026 (`evidence/bench-smoke`): B1 1 job hàng đợi/đồng bộ, B2 100 req/s và bộ trùng ở cả hai phương án — số chuẩn khớp số đếm.

Lịch: chuẩn bị và chạy thử xong 23/11/2026; đo chính thức bắt đầu 23/11/2026 14:29 (`evidence/bench-20261123`).
