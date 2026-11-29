# Chat và thả tim livestream trên VPS — 25/11/2026

Lệnh: `bash bench/scripts/run_live_events_docker.sh 1000 10000 10 3` (chạy trên VPS, từ /opt/pipevid).

- Tải dồn vào một **backend đo riêng** `bench-live`: cùng image `pipevid-backend:0.0.16` và cùng biến môi trường với bản triển khai, `RATE_LIMIT_ENABLED=false`, chỉ nghe 127.0.0.1:18082. Site công khai vẫn giữ giới hạn tần suất.
- Đi qua SRS thật (ffmpeg phát RTMP, mở một buổi live thật), Redis Stream thật và live-agg thật của bản triển khai (1 bản).
- Bộ tạo tải: `live_events_check.mjs` trong container `node:22-alpine` trên cùng VPS; đồng thời 20; 10 tài khoản `bench_live_*@bench.test`.

| Lần | Chat lưu/gửi | Tim lưu/gửi | Người chat | Hội tụ | Chat p50/p95 | Tim p50/p95 | Thời gian gửi |
|---|---|---|---|---|---|---|---|
| 1 | 1.000/1.000 | 10.000/10.000 | 10 | 11 ms | 60,6 / 147,6 ms | 20,0 / 65,8 ms | 13,2 s |
| 2 | 1.000/1.000 | 10.000/10.000 | 10 | 13 ms | 64,7 / 113,3 ms | 22,6 / 69,9 ms | 14,5 s |
| 3 | 1.000/1.000 | 10.000/10.000 | 10 | 8 ms | 60,1 / 102,4 ms | 21,8 / 65,2 ms | 13,6 s |

CPU đỉnh theo container (`docker_stats.csv`): bench-live 96 %, bộ tạo tải (node) khoảng 115–119 %, PostgreSQL 67 %, Redis 30 %, live-agg 16 %. Transcode worker lên khoảng 200 % ngay **sau** mỗi lần (16:23:13, 16:24:16, 16:25:18) khi chuyển mã bản replay của buổi vừa kết thúc, nên không trùng với thời gian gửi yêu cầu.

So với đợt đo trên máy cá nhân ngày 21/10/2026 (`LIVE_EVENTS_21_10_2026.md`): cùng tải 1.000 chat + 10.000 tim, sai số vẫn là 0. p95 chat trên VPS thấp hơn (102–148 ms so với 162–167 ms), p95 tim cao hơn (65–70 ms so với 52–54 ms). Hai máy khác nhau nên không so sánh trực tiếp.

Chưa làm lại trên VPS: kịch bản live-agg dừng giữa chừng (sau COMMIT, trước XACK).
