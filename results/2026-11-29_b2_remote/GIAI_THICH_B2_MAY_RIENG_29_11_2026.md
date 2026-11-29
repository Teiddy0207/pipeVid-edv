# B2 đo lại với bộ tạo tải trên máy riêng — 29/11/2026

Góp ý GVHD 28/11: "Redis chỉ đạt 808,6–855,1 req/s — tách máy sinh tải, chạy lại, ghi môi trường, CPU/RAM, số lần chạy, lý do khác biệt".

## Cách đo (giống 23/11, chỉ khác vị trí bộ tạo tải)
- Server: VPS 42.96.2.33 (3 vCPU Xeon 8171M, 5,8 GiB), backend đo cùng image `pipevid-backend:0.0.16`, tắt giới hạn tần suất HTTP,
  quy tắc vé ≥ 10 s và chống trùng 60 s giữ nguyên; 700 tài khoản đăng nhập × 50 video; view-sync chu kỳ 2 phút.
- Bộ tạo tải: **máy cá nhân riêng** (8 CPU), k6 v0.56.0 + `pipebench authtickets`, gửi qua Internet (RTT ≈ 28 ms).
  Cổng backend đo mở công khai nhưng iptables `DOCKER-USER` chỉ cho IP của máy tạo tải (đã gỡ sau khi đo).
- 100 / 500 / 1.000 yêu cầu/giây × 30 s × 3 lần, mỗi phương án. Số chuẩn = số cặp (người xem, video) nhận HTTP 200 phía client.
- Lệnh: `bash bench/scripts/run_b2_remote.sh` (client) + `bench/scripts/b2_remote_server.sh` (server).

## Kết quả (lần 1 / 2 / 3)

| Tải đặt | Phương án | Tốc độ đạt (yêu cầu/giây) | p95 (ms, gồm ≈ 28 ms mạng) | Bị bỏ | Sai số | DB đủ số sau |
|---|---|---|---|---|---|---|
| 100/s | Redis + ghi lô | 98,9 / 98,9 / 99,9 | 36 / 76 / 40 | 31 / 30 / 0 | 0 | 28 / 68 / 70 s |
| 100/s | Ghi trực tiếp DB | 99,9 / 99,9 / 99,9 | 33 / 32 / 58 | 0 | 0 | 2 s |
| 500/s | Redis + ghi lô | 499,5 / 499,6 / 499,5 | 74 / 33 / 40 | 0 | 0 | 61 / 65 / 60 s |
| 500/s | Ghi trực tiếp DB | 499,5 / 498,4 / 499,6 | 36 / 41 / 38 | 0 / 36 / 0 | 0 | 2–3 s |
| 1.000/s | Redis + ghi lô | **974,4 / 998,9 / 997,6** | 300 / 95 / 169 | 739 / 0 / 35 | 0 | 53 / 52 / 56 s |
| 1.000/s | Ghi trực tiếp DB | **861,2 / 898,4 / 899,4** | 2.313 / 1.552 / 1.547 | 2.449 / 1.817 / 1.780 | 0 | 3 s |

CPU trong 30 s tải 1.000/s (docker stats, 100 % = 1 vCPU; vmstat toàn máy):

| Phương án | Backend đo | PostgreSQL | Redis | CPU máy còn trống |
|---|---|---|---|---|
| Redis + ghi lô | 86–91 % | 70–72 % | 29–31 % | 16–21 % |
| Ghi trực tiếp DB | 86–89 % | 113–118 % | 22–23 % | 6–7 % |

## So với 23/11 (bộ tạo tải chạy cùng VPS)
- Redis ở 1.000/s: 808,6–855,1 → **974,4–998,9** yêu cầu/giây (97–100 % tốc độ đặt); ghi trực tiếp: 575,5–590,9 → 861,2–899,4.
- Như vậy phần lớn khoảng hụt ngày 23/11 do k6 tranh CPU với hệ thống. Kết luận so sánh không đổi: cả hai sai số 0,
  Redis giữ gần đủ 1.000/s với p95 dưới 0,3 s, ghi trực tiếp không đạt (PostgreSQL > 1 vCPU do UPDATE chờ khóa cùng dòng, máy còn trống 6–7 %).
- p95 ở 100–500/s cao hơn 23/11 (≈ 30–75 ms so với 5–15 ms) vì nay gồm cả đường mạng (≈ 28 ms) và dao động của Internet.

## Giới hạn
- Mạng gia đình và Internet nằm giữa máy tạo tải và VPS: p95 phụ thuộc đường truyền, lần 1 của Redis 1.000/s (p95 300 ms, 739 bị bỏ) có thể do dao động mạng.
- Ba lần mỗi cấu hình; một máy tạo tải.
- Lần chạy 1 bị chặn ở firewall (luật DOCKER-USER chặn cả gói trả lời — sửa bằng `--ctorigsrc`), lần 2 dừng ở bước đổi chế độ (làm mới token gọi nhầm backend đã tắt); log giữ ở `run_attempt1_firewall_blocked_replies.log` và `run.log`.
- IP của máy tạo tải đã được thay bằng `<IP-may-tao-tai>` trong log.

## FR-13 Bài đăng (cùng ngày, sau khi B2 xong)
`bench/results/2026-11-29_fr13/` — `node bench/scripts/fr13_check.js https://pipevid.quanh.top …`: 14/14 PASS
(khách 401; rỗng / > 2.000 ký tự → 400; đăng bài kèm ảnh từ giao diện; khách xem được; B thích → 1, bỏ thích → 0;
B không thấy nút xoá, xoá qua API → 403; A xoá từ giao diện → bài biến mất, thích bài đã xoá → 404).

## Dọn dữ liệu
Sau khi đo, `cleanup_bench_data.sh` xoá mọi tài khoản `@bench.test` và video của chúng (có pg_dump trước): còn 3 tài khoản, 8 video.
