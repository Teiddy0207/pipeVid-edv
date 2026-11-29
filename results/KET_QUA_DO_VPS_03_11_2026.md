# Kết quả đo tải chính thức — VPS production, 03/11/2026

Tài liệu này tách riêng toàn bộ số liệu benchmark đã chạy thật trong phiên đo ngày 03/11/2026, dùng làm nguồn trích dẫn cho Chương 3 (`docs/do-an/phan/04-xay-dung-danh-gia.md`, bảng 3.4–3.6) và minh chứng nộp kèm đồ án. Số liệu thô (`.jsonl`, k6 JSON) nằm cùng thư mục này.

## 1. Môi trường đo

- Máy: VPS AZVPS Cheap 5 — 3 vCPU Xeon Platinum 8171M, RAM 5,8 GiB, Ubuntu 24.04 (`bench/results/MACHINE_VPS.md`).
- Đây cũng chính là máy chủ production của hệ thống. Stack production được **Stop** (không Destroy) trong suốt phiên đo để giải phóng cổng cho hạ tầng đo tách biệt (Postgres/NATS/Redis/MinIO riêng), sau đó **Deploy** lại nguyên trạng. Việc này lặp lại hai lần trong ngày 03/11/2026: phiên đầu (Bảng 1, 3, idempotency, N=20 của Bảng 2) và phiên thứ hai (N=1, N=5 của Bảng 2, bổ sung sau khi GVHD yêu cầu đủ ma trận 3 mức tải). Cả hai lần đều xác nhận `pipevid.quanh.top` trả 200 sau khi Deploy lại.
- Công cụ: `ffmpeg` 6.1.1, `k6` v0.56.0, `bench/cmd/pipebench`.
- CPU/RAM lấy mẫu trên toàn máy (3 vCPU), không tách riêng theo tiến trình. Backend chạy `BENCHMARK_MODE=true`, `RATE_LIMIT_ENABLED=false`, `PG_POOL_MAX=10`.
- Clip thử: tổng hợp, 30 giây (ma trận chính), có thêm dữ liệu phụ 120 giây ở mức tải 1 và 5 job (không bắt buộc, không đưa vào kết luận chính).

## 2. Bảng 1 — Đối chứng hàng đợi vs đồng bộ, theo mức tải (clip 30s)

| Mức tải (job đồng thời) | Phương án | Confirm p95 | T2 p95 | Throughput | CPU TB/đỉnh |
| --- | --- | --- | --- | --- | --- |
| 1 | NATS queue | 13,6 ms | 23,6 s | 2,5 job/phút | 84–86% / 95–97% |
| 1 | Đồng bộ trong request | 24.923,6 ms | 24,9 s | 2,4 job/phút | 87–100% / 91–100% |
| 5 | NATS queue | 34,0 ms | 114,2 s | 2,6 job/phút | 84–86% / 95–97% |
| 5 | Đồng bộ trong request | 102.924,2 ms | 102,9 s | 2,9 job/phút | 87–100% / 91–100% |
| 20 | NATS queue | 71,3 ms | 447,9 s | 2,5 job/phút | 84–86% / 95–97% |
| 20 | Đồng bộ trong request | 398.204,1 ms | 398,1 s | 3,0 job/phút | 87–100% / 91–100% |

Nguồn thô: `b1_queue.jsonl`, `b1_sync.jsonl`.

**Nhận xét:** Queue giữ confirm p95 < 100 ms ở mọi mức tải; đồng bộ tăng gần tuyến tính theo thời gian FFmpeg chạy thật. T2/throughput hai phương án gần nhau vì cùng bị giới hạn CPU của máy (3 vCPU) — không chứng minh hàng đợi làm FFmpeg nhanh hơn, chỉ cho thấy hàng đợi tách được độ trễ phản hồi API khỏi thời gian xử lý nền.

## 3. Bảng 2 — Ảnh hưởng số lượng worker, theo 3 mức tải (1, 5, 20 job), clip 30s

Đo bổ sung ngày 03/11/2026 (phiên thứ hai, cùng ngày) ở mức 1 và 5 job để khớp đủ ma trận 3 mức tải × 4 số đo theo yêu cầu GVHD — cùng máy, cùng phương pháp, cùng lần Stop/Deploy qua Komodo như phiên đo đầu.

| Mức tải (job) | Số worker | T2 p95 | Throughput | CPU TB/đỉnh | RAM đỉnh |
| --- | --- | --- | --- | --- | --- |
| 1 | 1 | 23,4 s | 2,55 job/phút | 86,0% / 93,9% | 1.114 MB |
| 1 | 2 | 23,5 s | 2,51 job/phút | 85,3% / 94,3% | 1.157 MB |
| 1 | 3 | 22,8 s | 2,62 job/phút | 85,9% / 91,9% | 1.186 MB |
| 5 | 1 | 119,7 s | 2,50 job/phút | 86,6% / 97,0% | 1.303 MB |
| 5 | 2 | 108,5 s | 2,76 job/phút | 93,3% / 99,3% | 1.538 MB |
| 5 | 3 | 102,9 s | 2,91 job/phút | 96,5% / 99,3% | 1.784 MB |
| 20 | 1 | 443,3 s | 2,57 job/phút | 86,5% / 95,6% | 1.461 MB |
| 20 | 2 | 414,6 s | 2,89 job/phút | 94,8% / 99% | 1.586 MB |
| 20 | 3 | 404,3 s | 2,96 job/phút | 97,3% / 100% | 1.868 MB |

Nguồn thô: `b4_workers.jsonl` (9 dòng: 3 mức tải × 3 số worker).

**Nhận xét:** Ở cả 3 mức tải, tăng worker 1→3 chỉ cải thiện T2 p95 khoảng 2–14% và throughput khoảng 3–16% — không tuyến tính. Ở mức tải thấp (1 job), CPU trung bình đã ở 85–86% ngay cả với 1 worker vì chỉ có 1 job để xử lý, nên thêm worker không tạo thêm công việc chạy song song thật; khác biệt giữa số worker chỉ rõ dần khi mức tải đủ lớn (5 và 20 job) để nhiều worker cùng chạy FFmpeg song song. CPU trung bình đạt 97,3% ở mức 20 job/3 worker → nút thắt là CPU của máy (3 vCPU), không phải số worker hay cấu hình hàng đợi.

## 4. Bảng 3 — Sai số lượt xem theo tải đặt, Redis batch vs ghi trực tiếp DB

| Tải đặt | Phương án | RPS đạt | p95 | Dropped iterations | Lượt xem mất | DB hội tụ sau |
| --- | --- | --- | --- | --- | --- | --- |
| 100 req/s | Redis + batch | 100,0 | 5,71 ms | 0 | 0 | ~70–82 s |
| 100 req/s | UPDATE trực tiếp DB | 100,0 | 6,13 ms | 0 | 0 | < 2,1 s |
| 500 req/s | Redis + batch | 499,9 | 13,39 ms | 0 | 0 | ~70–82 s |
| 500 req/s | UPDATE trực tiếp DB | 496,2 | 328,33 ms | 111 | 0 | < 2,1 s |
| 1.000 req/s | Redis + batch | 956,3 | 750,17 ms | 1.288 | 0 | ~70–82 s |
| 1.000 req/s | UPDATE trực tiếp DB | 573,5 | 3.843,90 ms | 11.265 | 0 | < 2,1 s |

Nguồn thô: `b2_redis.jsonl`, `b2_direct_db.jsonl`, `b2_k6_redis_*.json`, `b2_k6_direct_db_*.json`.

**Nhận xét:** 0 lượt xem mất ở mọi mức tải, cả hai phương án. Khác biệt là khả năng giữ RPS: ghi trực tiếp DB rớt rõ từ 500 req/s trở lên (dropped 111 → 11.265); Redis batch giữ RPS sát mức đặt tới 500 req/s, chỉ rớt đáng kể ở 1.000 req/s. Đổi lại, Redis batch có độ trễ hội tụ dữ liệu xuống PostgreSQL ~70–82 giây (qua `view-sync`), trong khi ghi trực tiếp DB hội tụ dưới 2,1 giây.

## 5. Kiểm thử idempotency (chạy lại chính thức)

| Script | Kết quả | Ghi chú |
| --- | --- | --- |
| `bench/scripts/e2e_transcode.sh` | 29/29 PASS | Callback trùng song song, chữ ký sai/hết hạn, callback job cũ (tương ứng TC-08/09/10) |
| `bench/scripts/idempotency_redelivery.sh` | 13/13 PASS | Dừng worker sau webhook trước ACK, NATS giao lại job (tương ứng TC-11) |

## 6. Dữ liệu bổ sung (không bắt buộc, không đưa vào kết luận chính)

- Clip 120 giây, mức tải 1 và 5 job (queue + đồng bộ): nằm trong `b1_queue.jsonl`/`b1_sync.jsonl`, phát sinh ngoài kế hoạch ban đầu khi chạy script.
- B3 (độ trễ tải HLS segment/playlist trên localhost): `b3_hls.jsonl` — không dùng để kết luận độ trễ livestream ngoài Internet thật.

## 7. Lưu ý về nguồn dữ liệu

`bench/results/tables.md` (sinh tự động bởi `make_tables.py`) gộp **toàn bộ lịch sử** các lần chạy (bao gồm cả dữ liệu sơ bộ tháng 10/2026), không chỉ đợt 03/11/2026 này. Khi trích số liệu cho báo cáo, chỉ dùng các bảng trong tài liệu này (hoặc trực tiếp từ các file `.jsonl` cùng thư mục), không dùng thẳng `tables.md` để tránh lẫn số liệu giữa hai đợt đo.

Báo cáo tổng hợp đo trên máy cá nhân tháng 10/2026 (async/sync, view counter) đã rút khỏi tài liệu kết luận và lưu tại `bench/results/prelim/BENCHMARK_RESULTS_2026-10_laptop.md`; riêng phần live events tách sang `bench/results/LIVE_EVENTS_21_10_2026.md`.
