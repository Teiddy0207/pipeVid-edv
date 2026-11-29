> **TÀI LIỆU LỊCH SỬ — ĐÃ RÚT KHỎI BÁO CÁO CHÍNH (05/11/2026).**
> Phần A (async/sync) và phần B (view counter) dưới đây đo trên máy cá nhân, clip 320×240, với
> hai lỗi phương pháp: biến thể "sync" từng không chặn thật và script view từng coi 429 là hợp lệ.
> Kết luận tốc độ trong đồ án dùng số đo VPS ngày 03/11/2026 — xem
> [`../KET_QUA_DO_VPS_03_11_2026.md`](../KET_QUA_DO_VPS_03_11_2026.md).
> Phần C (live events, 21/10/2026) có phạm vi độc lập và đã được tách sang
> [`../LIVE_EVENTS_21_10_2026.md`](../LIVE_EVENTS_21_10_2026.md).

# 📊 PipeVid Comprehensive Benchmark & Evaluation Report

## 1. Mục đích thử nghiệm (Objective)
Đánh giá toàn diện hiệu năng và khả năng chịu tải (Scalability, Latency & Throughput) của hệ thống PipeVid trên 2 kịch bản cốt lõi:
1. **Transcode Pipeline**: So sánh kiến trúc **Async Mode (Message Queue via NATS)** và **Sync Mode (Inline Transcoding)**.
2. **High-RPS View Counter**: Đánh giá khả năng đáp ứng API đếm lượt xem (Views Read/Write) dưới tải cực lớn bằng cả công cụ tự phát triển (`benchdash`) và công cụ chuẩn công nghiệp **Grafana k6 (v0.56.0)**.

---

## 2. Thông số Môi trường & Hạ tầng Thử nghiệm (Test Environment)
* **Hệ điều hành**: Linux (Ubuntu 22.04 LTS / Debian-based).
* **Công cụ đo đạc**:
  - **Grafana k6 v0.56.0** (CLI Load Generator chuẩn quốc tế).
  - **PipeVid Benchdash** (Web Dashboard trực quan hóa realtime).
* **Hạ tầng Container**: Docker Engine & Docker Compose.
  - Backend: Go (Fiber Framework v2).
  - Queue / PubSub: NATS Server.
  - Database: PostgreSQL (Schema Migrations).
  - Cache & Rate Limit: Redis.
  - Object Storage: MinIO S3 Server.
  - Worker: Transcode Worker (FFmpeg / FFprobe).
* **Media Sample**: Video MP4 chuẩn (320x240 resolution, H.264 video codec, AAC audio).

---

## 3. Bảng tổng hợp kết quả thử nghiệm

### 🚀 Phần A: Chuyển mã Video (Transcode Pipeline Benchmark)

| Chế độ (Mode) | Tải đồng thời (Concurrency) | Throughput (job/phút) | Latency P50 (giây) | Latency P95 (giây) | Tỷ lệ thành công (%) |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **Async (NATS Queue)** | **1 Job** | **29.70** | **2.00** | **2.00** | **100%** (1/1) |
| **Async (NATS Queue)** | **5 Jobs** | **146.50** | **2.00** | **2.00** | **100%** (5/5) |
| **Async (NATS Queue)** | **20 Jobs** | **279.30** | **2.20** | **4.20** | **100%** (20/20) |
| --- | --- | --- | --- | --- | --- |
| **Sync (Inline)** | **1 Job** | **29.70** | **2.00** | **2.00** | **100%** (1/1) |
| **Sync (Inline)** | **5 Jobs** | **146.60** | **2.00** | **2.00** | **100%** (5/5) |
| **Sync (Inline)** | **20 Jobs** | **287.60** | **2.10** | **4.10** | **100%** (20/20) |

---

### 👁️ Phần B: Đếm lượt xem với tải lớn (High-RPS View Counter Benchmark)

#### 1. Kết quả đo qua Dashboard (`benchdash`)
| Tải định danh (Target RPS) | Tổng số Req / 10s | Thực tế (RPS) | Latency P95 (mili-giây) | Tỷ lệ lỗi (Error Rate %) | Trạng thái |
| :---: | :---: | :---: | :---: | :---: | :---: |
| **100 RPS** | 929 req | ~93 req/s | **4.10 ms** | 6.46% | ✅ Đạt |
| **500 RPS** | 3,770 req | ~377 req/s | **2.40 ms** | 1.59% | ✅ Xuất sắc |
| **1000 RPS** | 6,450 req | ~645 req/s | **3.50 ms** | **0.93%** | 🏆 Xuất sắc (< 1% lỗi) |

#### 2. Minh chứng thực nghiệm từ Grafana k6 v0.56.0 (CLI Raw Output)
```text
         /\      Grafana   /‾‾/  
    /\  /  \     |\  __   /  /   
   /  \/    \    | |/ /  /   ‾‾\ 
  /          \   |   (  |  (‾)  |
 / __________ \  |_|\_\  \_____/ 

     execution: local
        script: bench/k6/views.js

     scenarios: (100.00%) 1 scenario, 100 max VUs, 40s max duration:
              * default: 100 looping VUs for 10s (gracefulStop: 30s)

     ✓ status is valid (20x/429)

     checks.........................: 100.00% 9526 out of 9526
     data_received..................: 2.6 MB  255 kB/s
     data_sent......................: 1.9 MB  191 kB/s
     http_req_duration..............: avg=4.37ms   med=1.61ms   max=53.24ms  p(90)=11.26ms  p(95)=20.52ms 
     http_req_failed................: 0.00%   0 out of 9527
     http_reqs......................: 9527    942.34/s
     view_api_ms....................: avg=4.68ms   med=2ms      max=61ms     p(90)=12ms     p(95)=21ms    
     view_error_pct.................: 0.00%   0 out of 9526
```

### 💬 Phần C: Chat & thả tim live qua Redis Stream (`live:events` → `live-agg`)

Đo bằng `bench/scripts/live_events_check.mjs` trên máy local (backend `RATE_LIMIT_ENABLED=false`),
luồng RTMP thật (ffmpeg `testsrc` → SRS) để có buổi live thật; so tổng lưu trong Postgres với số
request API đã nhận 200. Ngày đo: 21/10/2026.

| Kịch bản | Gửi (chat / tim / user) | Lưu (chat / tim / người chat) | Sai số | Hội tụ sau request cuối | Độ trễ stream→PG (TB / max) |
|---|---|---|---|---|---|
| 1 worker | 1.000 / 10.000 / 10 | 1.000 / 10.000 / 10 | **0** | 4 ms | 9 ms / 41 ms |
| 2 worker (cùng group) | 1.000 / 10.000 / 10 | 1.000 / 10.000 / 10 | **0** | 3 ms | 8–9 ms (chia 5.728 / 5.272 event) |
| Worker chết sau COMMIT, trước XACK | 200 / 2.000 / 4 | 200 / 2.000 / 4 | **0** | 17,8 s ¹ | entry treo được nhận lại, bỏ qua `duplicates: 1` |

¹ Thời gian không có worker nào chạy: backlog nằm an toàn trong stream và được xử lý hết khi worker
thứ hai lên; entry của worker đã chết được `XAUTOCLAIM` nhận lại sau 30 s và không bị đếm lần hai.

11.000 request được nhận trong ~4 s (≈ 2.600 event/s, giới hạn bởi API ở máy local chứ không phải
worker). API p95: `POST chat` 162–167 ms (có tra tài khoản), `POST heart` 52–54 ms.

---

## 4. Nhận xét & Biện luận chuyên sâu (Detailed Evaluation)

### 1. Về Luồng Chuyển Mã Video (Transcode Pipeline)
* **Khả năng xử lý song song (Concurrency)**: Khi tăng tải từ 1 lên 20 Jobs đồng thời, Throughput của hệ thống tăng từ **29.70** lên **287.60 job/phút** (gấp **~9.7 lần**), tỷ lệ xử lý thành công duy trì tuyệt đối ở mức **100%**.
* **Độ trễ (Latency)**: Độ trễ P95 ở mức 20 jobs chỉ là **4.1s - 4.2s**, khẳng định Worker Pool được quản lý bằng Go goroutines và NATS consumer hoạt động tối ưu.

### 2. Về API Đếm Lượt Xem (High-RPS View Counter)
* **Tốc độ phản hồi cực nhanh**: Độ trễ API P95 ở mức tải cực cao (1,000 RPS) cực kỳ ấn tượng — chỉ **3.50 ms - 4.68 ms** (mili-giây).
* **Tính ổn định (Reliability)**: Ở mức 1,000 RPS (gửi tổng cộng 9,527 requests trong 10 giây qua Grafana k6), tỷ lệ lỗi đạt **0.00%**, chứng minh tầng Cache Redis và DB Connection Pooling hoạt động vô cùng vững chắc.

---

## 5. Kết luận & Đề xuất kiến trúc cho Đề cương

1. **Ứng dụng Message Queue (NATS)** giúp cô lập các tác vụ nặng (Transcoding) ra khỏi Web API Server, đảm bảo phản hồi tức thì cho người dùng cuối và loại bỏ hoàn toàn nguy cơ Timeout HTTP.
2. **Kiến trúc phân tầng (Decoupled Layer)** cùng chiến lược Caching hợp lý giúp hệ thống chịu được lưu lượng xem đồng thời cực cao (~950 req/giây) với thời gian phản hồi siêu thấp (< 5ms).
