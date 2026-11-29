# Kết quả đo live events (`live:events` → `live-agg`) — máy local, 21/10/2026

Đợt đo này thuộc phạm vi **chat và tim livestream qua Redis Stream**, tách riêng với các bảng
benchmark transcode/view. Số liệu async/sync và view counter trong báo cáo chính thức lấy từ
đợt đo VPS ngày 03/11/2026 ([`KET_QUA_DO_VPS_03_11_2026.md`](KET_QUA_DO_VPS_03_11_2026.md)),
không dùng số liệu lịch sử ở đây.

Đo bằng `bench/scripts/live_events_check.mjs` trên máy cá nhân (cấu hình
[`MACHINE.md`](MACHINE.md); backend `RATE_LIMIT_ENABLED=false`), luồng RTMP thật (ffmpeg
`testsrc` → SRS) để có buổi live thật; so tổng lưu trong Postgres với số request API đã nhận 200.
Ngày đo: 21/10/2026.

## Bảng — sai số và hội tụ

| Kịch bản | Gửi (chat / tim / user) | Lưu (chat / tim / người chat) | Sai số | Hội tụ sau request cuối | Độ trễ stream→PG (TB / max) |
|---|---|---|---|---|---|
| 1 worker | 1.000 / 10.000 / 10 | 1.000 / 10.000 / 10 | **0** | 4 ms | 9 ms / 41 ms |
| 2 worker (cùng group) | 1.000 / 10.000 / 10 | 1.000 / 10.000 / 10 | **0** | 3 ms | 8–9 ms (chia 5.728 / 5.272 event) |
| Worker chết sau COMMIT, trước XACK | 200 / 2.000 / 4 | 200 / 2.000 / 4 | **0** | 17,8 s ¹ | entry treo được nhận lại, bỏ qua `duplicates: 1` |

¹ Thời gian không có worker nào chạy: backlog nằm an toàn trong stream và được xử lý hết khi worker
thứ hai lên; entry của worker đã chết được `XAUTOCLAIM` nhận lại sau 30 s và không bị đếm lần hai.

11.000 request được nhận trong ~4 s (≈ 2.600 event/s, giới hạn bởi API ở máy local chứ không phải
worker). API p95: `POST chat` 162–167 ms (có tra tài khoản), `POST heart` 52–54 ms.

## Giới hạn của đợt đo

* Máy local, không phải VPS; rate limit tắt nên con số throughput chỉ có tính tham khảo cho
  đường ống `XADD → XREADGROUP → COMMIT → XACK`, không phải số chịu tải của hệ thống.
* Chưa chạy lại trên VPS trong đợt 03/11/2026.
