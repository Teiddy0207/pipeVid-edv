# Giải thích số liệu đo B1/B2 ngày 23/11/2026

Đợt đo chạy trên VPS2 từ 14:29 đến 17:03 ngày 23/11/2026, theo kế hoạch chốt trước tại `bench/KE_HOACH_DO_B1_B2.md`. Toàn bộ dữ liệu thô nằm trong `bench-20261123/`:
- `run.log`, `00_setup.txt`;
- `b1_*.jsonl`, `b1_jobs_timeline.csv`, `b1_worker_log.txt`;
- `k6_*.json` (tổng hợp của k6) và `k6_*.client.csv.gz` (từng request phía client);
- `docker_stats.csv`;
- `b2_summary_corrected.json` (bảng B2 đã tính lại, xem mục 4.1).

Mọi con số dưới đây lấy từ các file đó và đã được kiểm lại. Những chỗ bị loại hoặc phải tính lại được nêu rõ ở mục 6.

## 1. Điều kiện đo

| Mục | Giá trị |
|---|---|
| Máy | VPS 3 vCPU Xeon Platinum 8171M (KVM), RAM 5,8 GiB, Ubuntu 24.04.5, kernel 6.8; CPU nền idle 92–99 %, steal 0 |
| Image | backend `0.0.16` (`a39160de…`); backend đồng bộ `0.0.16-sync` (`eaf915ea…`, cùng binary, cùng FFmpeg 7.0.2 với worker); transcode-worker `0.0.2` (`90ea935a…`) |
| Giới hạn CPU | worker và backend đồng bộ **cùng** `cpus 2.0`, `cpu_shares 512` |
| Đầu ra | đúng 2 mức HLS 720p + 480p, `libx264 veryfast` |
| Clip | `test_1080p_30s.mp4` (sha256 `2018c755…69c4`); chuỗi N = 200 dùng clip 2 s cùng định dạng |
| Bộ tạo tải | `pipebench` và k6 v0.56.0, **chạy chung VPS** (hạn chế) |
| view-sync | chu kỳ 2 phút |
| Số lần | 3 lần độc lập mỗi cấu hình; không gộp ba lần thành một p95 |

**Khác đợt 03/11:**
- Hai phương án B1 bị giới hạn CPU như nhau. Lần trước biến thể đồng bộ dùng được cả 3 vCPU.
- B2 không bật `BENCHMARK_MODE`. Người xem là 700 tài khoản đã đăng nhập, xem 50 video, dùng vé thật giữ ≥ 11 s.
- Mỗi cấu hình đo 3 lần thay vì 1 lần.

## 2. Các đại lượng

- **confirm-upload:** thời gian API trả lời xác nhận upload, đo phía client. Tệp đã PUT xong vào kho nên thời gian PUT không được tính. Ở chế độ đồng bộ, con số này gồm cả thời gian FFmpeg.
- **T2:** từ `queued_at` đến `transcode_completed_at` trong DB, tức chờ hàng đợi + chuyển mã.
- **p95:** tính theo nearest-rank, luôn kèm N. Với N = 1 thì p95 là giá trị duy nhất; với N = 5 thì p95 là giá trị lớn nhất. Vì vậy chỉ tiêu ≤ 500 ms được đánh giá bằng chuỗi N = 200.
- **CPU theo container:** từ `docker stats`, khoảng 1 mẫu mỗi 2 s. 100 % = 1 vCPU; máy có tối đa 300 %. CPU của k6 và `pipebench` (chạy trên host) không có trong `docker stats`.
- **Số chuẩn B2:** số cặp (tài khoản, video) khác nhau được trả HTTP 200, lấy từ log phía client. Không đọc bộ đếm đang được kiểm.

## 3. B1 — Hàng đợi so với xử lý đồng bộ

### 3.1 Hàng đợi (NATS, 1 worker)

| Lần | Job | confirm p50 / p95 (ms) | Chờ hàng đợi p95 (s) | Chuyển mã p50 (s) | T2 p50 / p95 (s) | Xong cả lô (s) | Job/phút | Thành công |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 10,6 / 10,6 | 0 | 27,0 | 27,0 / 27,0 | 27,3 | 2,20 | 1/1 |
| 1 | 5 | — | — | — | — | — | — | **0/5, lỗi phía client** (mục 6) — bị loại |
| 1* | 5 | 30,1 / 38,1 | 113,4 | 28,1 | 85,5 / 140,9 | 141,0 | 2,13 | 5/5 |
| 1 | 20 | 106,9 / 129,2 | 480,9 | 26,6 | 268,7 / 507,8 | 534,6 | 2,24 | 20/20 |
| 2 | 1 | 4,8 / 4,8 | 0 | 26,0 | 26,0 / 26,0 | 26,2 | 2,29 | 1/1 |
| 2 | 5 | 7,8 / 9,2 | 105,6 | 26,3 | 78,5 / 131,9 | 132,3 | 2,27 | 5/5 |
| 2 | 20 | 23,5 / 30,7 | 480,4 | 26,5 | 266,1 / 506,7 | 533,4 | 2,25 | 20/20 |
| 3 | 1 | 5,4 / 5,4 | 0 | 26,9 | 26,9 / 26,9 | 27,3 | 2,20 | 1/1 |
| 3 | 5 | 9,5 / 10,5 | 105,1 | 26,3 | 78,7 / 131,6 | 131,7 | 2,28 | 5/5 |
| 3 | 20 | 26,0 / 31,2 | 491,5 | 27,1 | 274,0 / 518,1 | 544,6 | 2,20 | 20/20 |

**Chuỗi confirm-upload N = 200** (40 lô × 5 request đồng thời, clip 2 s): **200/200 thành công**; min 5,06 ms; p50 8,36 ms; **p95 14,48 ms**; p99 18,83 ms; max 21,97 ms; trung bình 9,05 ms.

**Mốc thời gian theo job** (`b1_jobs_timeline.csv`, đọc từ DB). Đo từ lúc ghi job (`queued_at`) đến lúc NATS xác nhận đã lưu (`job_published_at`):
- 1 job: 1,8 ms;
- chuỗi N = 200: p50 2,3 ms, p95 3,6 ms;
- lô 20 job đồng thời: p50 6,6 ms, p95 23,4 ms, max 29,6 ms.

Sau mốc đó, API trả lời ngay. Phần còn lại của T2 là chờ worker rảnh và chuyển mã. Không job nào bị giao lại trong suốt đợt đo: dòng `attempt: 2` duy nhất trong `b1_worker_log.txt` là của bài F2 lúc 11:05, chạy trước đợt đo.

### 3.2 Đồng bộ (FFmpeg chạy trong request)

| Lần | Job | confirm p50 / p95 | Xong cả lô (s) | Job/phút | RAM backend đồng bộ đỉnh | RAM máy đỉnh | Thành công |
|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 26,4 s / 26,4 s | 26,4 | 2,27 | 0,3 GB | 1,8 GB | 1/1 |
| 1 | 5 | 136,5 s / 136,7 s | 136,7 | 2,19 | 1,47 GB | 2,9 GB | 5/5 |
| 1 | 20 | 547,7 s / 547,9 s | 547,9 | 2,19 | **5,0 GB** | **5,74 GB** | 20/20 |
| 2 | 1 | 26,5 s / 26,5 s | 26,5 | 2,26 | 0,3 GB | 1,5 GB | 1/1 |
| 2 | 5 | 131,3 s / 131,3 s | 131,3 | 2,28 | 1,49 GB | 2,6 GB | 5/5 |
| 2 | 20 | 605,6 s / 606,4 s | 606,4 | 1,98 | 5,0 GB | 5,79 GB | 20/20 — **bị nhiễu** (mục 6), bị loại |
| 2* | 20 | 589,0 s / 589,4 s | 589,4 | 2,04 | 4,9 GB | 5,75 GB | 20/20 |
| 3 | 1 | 27,1 s / 27,1 s | 27,1 | 2,22 | 0,3 GB | 1,5 GB | 1/1 |
| 3 | 5 | 133,1 s / 133,2 s | 133,2 | 2,25 | 1,48 GB | 2,6 GB | 5/5 |
| 3 | 20 | 554,4 s / 554,8 s | 554,8 | 2,16 | 5,0 GB | 5,76 GB | 20/20 |

\* Chạy lại ngày 25/11/2026 (`bench-rerun-20261125/`), cùng image và cùng cấu hình. Cả hai lần chạy lại đều chậm hơn ngày 23/11 khoảng 6–7 %: chuyển mã 28,1–28,8 s so với 26,3–27,1 s, đồng bộ 20 job 29,5 s/job so với khoảng 27,5 s/job. Trong lúc chạy không có container nào khác dùng CPU đáng kể và CPU steal bằng 0, nên chênh lệch được ghi nhận là dao động của máy giữa hai ngày; nguyên nhân chưa xác định.

RAM của backend đồng bộ là RSS đỉnh của các tiến trình FFmpeg do `pipebench` đo. RAM máy là `mem_used_peak` của toàn VPS (tổng 5,8 GiB).

### 3.3 Cách hiểu

1. **Chỉ tiêu p95 confirm-upload ≤ 500 ms: đạt.** p95 = 14,5 ms với N = 200. Trong lô 20 job đồng thời, p95 là 30,7–31,2 ms ở lần 2–3 và 129 ms ở lần 1. Phương án đồng bộ có p95 từ 26 s (1 job) đến 548–589 s (20 job; 589 s là lần chạy lại ngày 25/11).
2. **Thời gian chuyển mã ổn định**, 26–27 s cho clip 30 s với 2 vCPU. Ba lần lệch nhau dưới 1 s.
3. **T2 của hàng đợi tăng tuyến tính theo số job** vì chỉ có 1 worker. Job thứ k chờ khoảng (k − 1) × 26,5 s. Với 20 job, ước tính 19 × 26,5 ≈ 503 s; đo được chờ max 506–518 s. Phần tăng thêm là xếp hàng, không phải FFmpeg chậm đi.
4. **Thông lượng hai phương án như nhau, khoảng 2,2 job/phút** (≈ 60 / 26,5), vì cùng trần 2 vCPU. Hàng đợi không làm video xem được sớm hơn.
5. **Nút thắt là CPU của FFmpeg.** Ở lô 20 job: worker hoặc backend đồng bộ dùng trung bình khoảng 194–195 %, đỉnh khoảng 205 % (hết 2 vCPU). API của chế độ hàng đợi chỉ 3 % / 6 %, PostgreSQL 3–4 % / 12–17 %, NATS khoảng 0 %, MinIO khoảng 1 % / 24–26 %.
6. **Bộ nhớ là khác biệt mới so với 03/11.** Đồng bộ chạy cùng lúc N tiến trình FFmpeg, mỗi tiến trình khoảng 250–300 MB. Với 20 job, FFmpeg chiếm khoảng 5,0 GB và máy chạm 5,74–5,76 GB trên 5,8 GiB ở cả ba lần hợp lệ, sát mức bị OOM. Hàng đợi với 1 worker giữ worker ở khoảng 290 MB và máy ở khoảng 1,7 GB với cùng 20 job. Hàng đợi vì thế **giới hạn được số FFmpeg chạy đồng thời**; đồng bộ thì không.
7. **Trải nghiệm người dùng:** với đồng bộ, mọi job xong gần như cùng lúc (p50 ≈ p95), sau N × 26 s. Trên production, nginx cắt request sau 60 s, nên từ 5 job trở lên người dùng sẽ thấy lỗi hết thời gian chờ dù FFmpeg vẫn chạy tiếp. Với hàng đợi, API trả lời sau vài chục ms, job đầu xong sau 26 s, các job sau xong dần.

## 4. B2 — Đếm lượt xem: Redis + view-sync so với ghi thẳng PostgreSQL

Cả hai phương án dùng cùng chính sách: vé xem ≥ 10 s, chống trùng 60 s theo tài khoản và video. Chỉ tắt giới hạn tần suất HTTP. Có 700 tài khoản và 50 video.

### 4.1 Bộ lượt hợp lệ (mỗi request là một cặp khác nhau, tải cố định 30 s)

| Phương án | Tải đặt | Lần | Tải đạt (req/s) | Đã gửi | Bị bỏ (dropped) | Lỗi | p50 / p95 / p99 (ms) | Số chuẩn | PostgreSQL sau đồng bộ | Sai số | DB đủ sau |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Redis | 100 | 1 | 100,0 | 3.001 | 0 | 0 | 3,2 / 5,4 / 7,3 | 3.001 | 3.001 | **0** | 3 s¹ |
| Redis | 100 | 2 | 100,0 | 3.001 | 0 | 0 | 3,3 / 5,9 / 7,9 | 3.001 | 3.001 | **0** | 71 s |
| Redis | 100 | 3 | 100,0 | 3.001 | 0 | 0 | 3,1 / 5,6 / 7,6 | 3.001 | 3.001 | **0** | 72 s |
| Redis | 500 | 1 | 500,0 | 15.001 | 0 | 0 | 3,7 / 14,6 / 28,0 | 15.001 | 15.001 | **0** | 64 s |
| Redis | 500 | 2 | 500,0 | 15.001 | 0 | 0 | 3,7 / 14,2 / 23,4 | 15.001 | 15.001 | **0** | 63 s |
| Redis | 500 | 3 | 499,9 | 15.000 | 0 | 0 | 3,7 / 14,2 / 23,3 | 15.000 | 15.000 | **0** | 61 s |
| Redis | 1.000 | 1 | 808,6 | 24.961 | 5.040 | 0 | 1.589 / 2.891 / 3.013 | 24.961 | 24.961 | **0** | 50 s |
| Redis | 1.000 | 2 | 850,4 | 26.258 | 3.743 | 0 | 1.115 / 2.484 / 2.702 | 26.258 | 26.258 | **0** | 51 s |
| Redis | 1.000 | 3 | 855,1 | 26.448 | 3.553 | 0 | 1.301 / 2.167 / 2.266 | 26.448 | 26.448 | **0** | 52 s |
| Ghi thẳng DB | 100 | 1 | 100,0 | 3.001 | 0 | 0 | 3,9 / 6,7 / 8,8 | 3.001² | 3.001 | **0** | —² |
| Ghi thẳng DB | 100 | 2 | 100,0 | 3.001 | 0 | 0 | 3,8 / 6,4 / 8,6 | 3.001 | 3.001 | **0** | ≤ 1 s |
| Ghi thẳng DB | 100 | 3 | 100,0 | 3.001 | 0 | 0 | 3,8 / 6,4 / 8,3 | 3.001 | 3.001 | **0** | ≤ 1 s |
| Ghi thẳng DB | 500 | 1 | 499,5 | 14.987 | 14 | 0 | 5,2 / 212,4 / 268,3 | 14.987 | 14.987 | **0** | ≤ 1 s |
| Ghi thẳng DB | 500 | 2 | 499,4 | 14.985 | 16 | 0 | 6,2 / 168,3 / 266,6 | 14.985 | 14.985 | **0** | ≤ 1 s |
| Ghi thẳng DB | 500 | 3 | 498,9 | 14.970 | 31 | 0 | 5,3 / 113,9 / 308,1 | 14.970 | 14.970 | **0** | ≤ 1 s |
| Ghi thẳng DB | 1.000 | 1 | 575,5 | 18.794 | 11.207 | 0 | 3.266 / 3.800 / 3.906 | 18.794 | 18.794 | **0** | ≤ 1 s |
| Ghi thẳng DB | 1.000 | 2 | 581,8 | 18.817 | 11.183 | 0 | 3.278 / 3.851 / 3.898 | 18.817 | 18.817 | **0** | ≤ 1 s |
| Ghi thẳng DB | 1.000 | 3 | 590,9 | 19.179 | 10.822 | 0 | 3.278 / 3.642 / 3.838 | 19.179 | 19.179 | **0** | ≤ 1 s |

¹ Lần này view-sync tình cờ chạy ngay sau khi k6 kết thúc. Bình thường phải chờ đến chu kỳ kế tiếp (≤ 120 s).
² Số chuẩn đã được tính lại (mục 6). Độ trễ không đo được vì script chờ theo số chuẩn sai cho đến hết hạn chờ.

**Lệch tạm thời và mất vĩnh viễn (Redis).** Ngay sau khi k6 dừng, tổng mà API trả cho người xem (DB + bộ đếm Redis + lô đang đồng bộ) **đã bằng số chuẩn ở cả 9 lần**. Vậy người xem không thấy lệch. Phần nằm ở PostgreSQL thì trễ 50–72 s (trừ lần ¹), sau đó khớp tuyệt đối. **Mất vĩnh viễn = 0** ở cả 9 lần.

**CPU theo container trong lúc chạy** (trung bình / đỉnh, 100 % = 1 vCPU):

| Phương án, tải | API | PostgreSQL | Redis |
|---|---:|---:|---:|
| Redis, 500 req/s | 54–55 % / 61–64 % | 38–39 % / 44–51 % | 20–21 % / 22–32 % |
| Ghi thẳng DB, 500 req/s | 54–56 % / 60–64 % | 56–58 % / 67–78 % | 15–18 % / 17–48 % |
| Redis, 1.000 req/s | 66–67 % / 81–89 % | 63–65 % / 77–80 % | 20–23 % / 25–42 % |
| Ghi thẳng DB, 1.000 req/s | 59–60 % / 72–74 % | **78–81 % / 100–105 %** | 15–16 % / 19–21 % |

### 4.2 Bộ lượt trùng (1.000 cặp, mỗi cặp gửi 5 vé trong 10 s, 500 req/s)

| Phương án | Lần | Đã gửi | Lỗi | p95 (ms) | Được tính | Bị chặn | Số chuẩn (cặp khác nhau) | PostgreSQL sau đồng bộ |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Redis | 1 | 5.000 | 0 | 8,0 | 1.000 | 4.000 | 1.000² | 1.000 |
| Redis | 2 | 5.000 | 0 | 8,5 | 1.000 | 4.000 | 1.000 | 1.000 (sau 85 s) |
| Redis | 3 | 5.000 | 0 | 9,7 | 1.000 | 4.000 | 1.000 | 1.000 (sau 91 s) |
| Ghi thẳng DB | 1 | 5.000 | 0 | 11,0 | 1.000 | 4.000 | 1.000² | 1.000 |
| Ghi thẳng DB | 2 | 5.000 | 0 | 11,7 | 1.000 | 4.000 | 1.000 | 1.000 |
| Ghi thẳng DB | 3 | 5.000 | 0 | 7,6 | 2 | 4.998 | — | **không hợp lệ** (mục 6), bị loại |
| Ghi thẳng DB | 3* | 5.000 | 0 | 19,2 | 1.000 | 4.000 | 1.000 | 1.000 (≤ 1 s) |

\* Chạy lại ngày 25/11/2026 với token mới (`bench-rerun-20261125/`).

Ở cả 6 lần hợp lệ, mỗi cặp chỉ được tính đúng 1 lần và 4 lần gửi lại đều bị chặn: **0 lượt trùng lọt qua**.

### 4.3 Cách hiểu

1. **Độ chính xác như nhau:** sai số 0 ở mọi lần hợp lệ, cả hai phương án. Ghi thẳng DB không mất lượt vì `UPDATE … SET views = views + 1` là lệnh nguyên tử. Vấn đề của nó là tốc độ, không phải độ chính xác.
2. **100 req/s:** hai phương án gần như nhau (p95 5,4–5,9 ms so với 6,4–6,7 ms).
3. **500 req/s:** cả hai đạt tải đặt, nhưng ghi thẳng DB có **p95 114–212 ms** so với **14 ms** của Redis (chậm hơn khoảng 8–15 lần) và bị bỏ 14–31 request. PostgreSQL dùng 56–58 % CPU so với 38–39 % ở phương án Redis. Đây là dấu hiệu các lệnh ghi bắt đầu phải chờ khóa dòng.
4. **1.000 req/s:** **không phương án nào đạt chỉ tiêu** trên máy này.
   - Redis đạt **809–855 req/s** (81–86 %), p95 2,2–2,9 s, bị bỏ 3.553–5.040 request.
   - Ghi thẳng DB đạt **576–591 req/s** (58–59 %), p95 3,6–3,9 s, bị bỏ 10.822–11.207 request, PostgreSQL chạm đỉnh khoảng 100 % CPU.
   - Redis phục vụ được nhiều hơn 37–49 % (trung bình khoảng 43 %) và vẫn đếm đúng.
5. **Vì sao Redis chưa đạt 1.000 req/s:** mỗi lượt xem vẫn phải xác thực JWT, đổi vé và đọc video từ PostgreSQL. PostgreSQL vẫn dùng 63–65 % CPU ngay cả ở phương án Redis. Thêm vào đó, k6 chạy chung 3 vCPU và báo `Insufficient VUs, reached 2100`. Tổng CPU của các container (API khoảng 67 %, DB khoảng 64 %, Redis khoảng 22 %) cộng phần của k6 đã gần hết 300 %, nên con số 809–855 req/s là **trần của cả máy khi bộ tạo tải chạy chung**, không phải trần riêng của Redis.
6. **So với 03/11** (Redis 956 req/s, p95 750 ms ở 1.000 req/s): lần đó bật `BENCHMARK_MODE`, có 1 video, khách không đăng nhập. Lần này có 700 tài khoản đăng nhập, vé thật, 50 video, nên mỗi request nặng hơn. Hai lần **không so trực tiếp** được với nhau; số chính thức là đợt 23/11.
7. **Cái giá của Redis:** PostgreSQL chỉ có đủ số lượt sau lần đồng bộ kế tiếp, đo được 50–72 s, tối đa theo thiết kế 120 s. Tổng hiển thị cho người xem vẫn đúng ngay. Hệ thống có thêm một tiến trình (view-sync) và các tình huống lỗi riêng; các tình huống này đã được kiểm ở F5/F6 (`GIAI_THICH_KET_QUA.md`).

## 5. Trả lời hai câu hỏi đo

| Câu hỏi | Trả lời ngắn | Số dẫn chứng |
|---|---|---|
| B1: tách chuyển mã khỏi API có giữ p95 confirm-upload ≤ 500 ms? | **Có.** Nhưng không làm video xem được sớm hơn | p95 14,5 ms (N = 200), 31–129 ms khi 20 job đồng thời; đồng bộ 26–589 s; thông lượng cả hai khoảng 2,0–2,3 job/phút; đồng bộ 20 job dùng 5,7 GB RAM |
| B2: Redis + ghi theo lô có lợi hơn ghi thẳng DB ở 1.000 req/s? | **Có lợi về khả năng phục vụ, không khác về độ chính xác. Chưa phương án nào đạt 1.000 req/s trên máy này** | Redis 809–855 req/s so với DB 576–591 req/s; ở 500 req/s p95 14 ms so với 114–212 ms; sai số 0 ở cả hai; PostgreSQL trễ 50–72 s |

## 6. Lần chạy lỗi, nhiễu và chỗ phải tính lại

| Cấu hình | Chuyện gì xảy ra | Xử lý |
|---|---|---|
| B1 hàng đợi, lần 1, 5 job | `pipebench` báo `Post ".../v1/studio/upload-url": EOF` ở job thứ 5. 4 video đã tạo vẫn ở `pending`, chưa được confirm (`b1_jobs_timeline.csv`); không job nào lên hàng đợi. Lỗi ở **phía client hoặc kết nối**, nghi do kết nối keep-alive bị đóng phía server. | Giữ log. **Đã chạy lại 25/11**: 5/5, confirm p95 38,1 ms |
| B1 hàng đợi, lần 1, 20 job | confirm p95 = 129 ms, cao gấp khoảng 4 lần lần 2–3. Lô này chạy ngay sau lần lỗi EOF; nguyên nhân chưa xác định. Vẫn dưới 500 ms. | Báo cả ba lần |
| B1 đồng bộ, lần 2, 20 job | 15:35:56–15:38:36, worker production chuyển mã bản phát lại live **"[Replay] test"** (3:09) của tài khoản `mitsu_ei`, dùng thêm trung bình 27 %, đỉnh 133 % CPU. Kết quả 606 s và 1,98 job/phút, so với 548–555 s và 2,16–2,19 job/phút ở lần 1 và 3. | Đánh dấu **bị nhiễu**, loại. **Đã chạy lại 25/11**: 20/20, 589,4 s, không có tiến trình chen |
| B2: Redis lần 1 (100 req/s), ghi thẳng DB lần 1 (100 req/s), lần 1 bộ trùng ở cả hai chế độ | Script ghi log phía client bằng `k6 --console-output`, mà chế độ này **ghi nối thêm**. 4 tag này trùng tên với lần chạy thử buổi trưa, nên file log có gấp đôi số dòng (ví dụ 6.002 dòng nhưng chỉ 3.001 chỉ số request khác nhau). `run.log` vì thế in số chuẩn hoặc số ghi nhận gấp đôi (6.002, 2.000). Lần ghi thẳng DB 100 req/s và hai lần bộ trùng còn chờ theo số chuẩn sai đến hết 330 s, nên độ trễ ghi là −1. | **Tính lại** bằng cách chỉ lấy đúng số dòng = số request k6 đã gửi (các dòng cũ nằm ở đầu file), khớp với `recorded` trong JSON của k6 và với PostgreSQL. Kết quả: sai số 0. Độ trễ của 3 lần đó ghi "không đo được". Bảng đã sửa: `b2_summary_corrected.json` |
| B2 ghi thẳng DB, bộ trùng, lần 3 | Token của 700 người xem được cấp lúc 15:54 và **hết hạn lúc 16:54:11–16:54:38** (JWT 1 giờ), còn lần chạy bắt đầu lúc 16:54:50. Request vẫn trả 200 nhưng bị coi là của khách, mà khách chung IP và trình duyệt thì chống trùng thành một người, nên chỉ 2 lượt được tính. | **Loại**, lỗi dàn dựng (script không làm mới token). Phụ chứng: token hết hạn không còn được tính là lượt xem của tài khoản. **Đã chạy lại 25/11** với token mới: 1.000 tính, 4.000 chặn, sai số 0 |
| `b2_redis.jsonl`, `b2_direct_db.jsonl` | Hai file rỗng. Nguyên nhân (tìm ra 25/11 trong `bench-main.nohup`): biểu thức `awk 'BEGIN{printf "%.6f", e>0?a/e:0}'` bị hiểu dấu `>` là ghi ra file, nên awk lỗi cú pháp, biến `rel` rỗng và `jq --argjson` từ chối (lặp 24 lần, đúng 24 lần chạy B2). Số liệu không mất, vì đã có trong `k6_*.json`, `k6_*.client.csv.gz` và các dòng `B2 …` của `run.log`. | Dùng `b2_summary_corrected.json` thay thế. Lỗi đã sửa: lần chạy lại 25/11 ghi `b2_direct_db.jsonl` đúng |

**Lần chạy lại ngày 25/11/2026** (`bench-rerun-20261125/`) dùng `run_b1b2_docker.sh` đã sửa: xóa log k6 cũ trước mỗi lần chạy, sửa biểu thức awk, thêm tùy chọn chạy riêng từng cấu hình (`B1Q_RUNS`, `B1S_RUNS`, `B2_RUNS`, `SKIP_CONFIRM`, `KIND_SUFFIX`, `TAG_SUFFIX`). Trong lúc chạy lại có hai trục trặc của chính bước chạy lại, đều đã ghi trong `run.log`:
- image `pipevid-backend-sync:0.0.16` không còn trên VPS (server không đăng nhập ghcr) nên lần đầu `bench-s` không khởi động; đã nạp lại đúng image `eaf915ea…` từ máy local bằng `docker save | docker load`;
- lần đầu chạy B2 thiếu clip 2 s (vì bỏ qua chuỗi N = 200) nên video mẫu chuyển mã `failed` và không cấp được vé; đã sửa để B2 tự tạo clip khi thiếu, rồi chạy lại.

## 7. Hạn chế cần nêu trong báo cáo

- Bộ tạo tải chạy chung máy với hệ thống. Ở 1.000 req/s, cả máy đã cạn CPU, nên trần đo được là trần của cả máy.
- Clip thử là clip tổng hợp, không phải cảnh quay thật. Chỉ có 2 mức đầu ra, clip tối đa 120 s.
- Chưa đo qua Internet thật hoặc từ nhiều vùng mạng.
- Ba lần hợp lệ của 3 cấu hình có một lần đo vào ngày khác (25/11), khi máy chậm hơn khoảng 6–7 %. Ba lần đo chưa đủ để tính khoảng tin cậy.
- Thí nghiệm số worker (1/2/3) chỉ có số đo ngày 03/11 (đo một lần, cấu hình khác); chưa đo lại.
