# ABR sau khi sửa — 29/11/2026

Góp ý GVHD 28/11: "ABR hạ chất lượng sau 18,9 s và khựng 15,97 s — cần giải thích hoặc sửa".

## Nguyên nhân (đo 25/11, `../2026-11-25_abr/`)
hls.js mặc định bắt đầu ở mức đầu tiên trong master playlist (720p ≈ 2,8 Mbit/s). Trên đường 1,2 Mbit/s,
segment 4 s đầu tiên ở 720p cần ≈ 9–10 s để tải → khung hình đầu 14,4 s, khựng 11,15 s lúc khởi động,
rồi khi hạ xuống 480p trình phát bỏ buffer 720p → khựng thêm 4,09 s.

## Sửa
- frontend `v0.0.19`, commit `949beff` (`src/components/common/player.tsx`): `startLevel: 0` cho VOD
  (hls.js sắp mức theo bitrate tăng dần → 0 = 480p). Livestream giữ nguyên (chỉ một mức).
- Image `ghcr.io/teiddy0207/pipevid-frontend:0.0.19`, digest `sha256:de057fdd59a8…`, deploy qua Komodo 29/11 ~08:15.

## Cách đo lại
```
PW_CORE=<playwright-core 1.49.1> node bench/scripts/abr_check.js cd0943d7-59f2-4d40-8742-7b701cb2d325 bench/results/2026-11-29_abr_after/runN
ABR_ORDER=full-first node bench/scripts/abr_check.js … fullbw_runN     # mạng đầy đủ, chỉ dùng số khởi động
```
Cùng video (120 s, 1080p nguồn → 720p + 480p, segment 4 s), cùng kịch bản với 25/11: Chrome trên máy cá nhân
(i.e. qua Internet thật, RTT ≈ 26 ms tới VPS), băng thông giới hạn bằng Chrome DevTools Protocol
(1.200 kbit/s 45 s → không giới hạn 40 s). Bằng chứng mức chất lượng là URL segment thật (`v480p_*.ts` / `v720p_*.ts`).

## Kết quả (3 lần mỗi kịch bản)

| Chỉ số | Trước (25/11, 1 lần hợp lệ) | Sau: run1 | run2 | run3 |
|---|---|---|---|---|
| 1,2 Mbit/s: mở trang → khung hình đầu | 14,4 s | 8,73 s | 8,35 s | 8,24 s |
| 1,2 Mbit/s: tổng khựng (số lần) | 15,97 s (8) | 5,96 s (9) | 6,06 s (9) | 6,00 s (9) |
| — trong đó khựng lúc khởi động | 11,15 s | 5,05 s | 5,13 s | 5,07 s |
| Hạ 720p → 480p | lúc 18,9 s (khựng 4,09 s) | không xảy ra | không | không |
| Pha bóp: segment 480p | 13/14 | 13/13 | 13/13 | 13/13 |
| Trả băng thông → lên 720p | 70,2 s | 61,3 s | 60,1 s | 62,4 s |
| Căn segment hai mức | 30/30 | 30/30 | 30/30 | 30/30 |
| Mạng đầy đủ: khung hình đầu | 3,05 s | 3,41 s | 3,37 s | 1,76 s |
| Mạng đầy đủ: lên 720p | (bắt đầu ở 720p) | segment 1, 4,0 s | segment 1, 4,1 s | segment 1, 2,5 s |

Ghi chú: các lần `fullbw_run*` trả mã thoát 1 vì kiểm tra "pha bóp phải tải 480p" không áp dụng
(hls.js đã tải hết 120 s trước khi bóp — giống `../2026-11-25_abr_run1_full_bw_first/`); chỉ dùng số khởi động.

## Kết luận và giới hạn
- Khựng tổng giảm ≈ 62 % (15,97 → ≈ 6,0 s), khung hình đầu trên mạng chậm giảm ≈ 41 % (14,4 → ≈ 8,4 s); không còn bước hạ mức gây khựng.
- Còn ≈ 5 s khựng lúc khởi động: segment 480p (≈ 1,0 Mbit/s video + âm thanh) gần bằng đường 1,2 Mbit/s,
  nên segment đầu vẫn cần ≈ 4–5 s. Muốn giảm thêm cần mức thấp hơn (360p) hoặc segment ngắn hơn — ngoài phạm vi (GVHD chốt đúng 2 mức).
- Các lần khựng nhỏ 0,06–0,17 s sau đó: 480p xấp xỉ băng thông nên buffer luôn sát đáy.
- Mạng đầy đủ: bắt đầu ở 480p nên segment đầu là 480p, lên 720p ngay từ segment 1 (≤ 4,1 s); khởi động 1,8–3,4 s so với 3,0 s trước đây (cùng khoảng dao động).
- Mỗi kịch bản 3 lần, một video, một trình duyệt, mạng giả lập — không đại diện cho mọi mạng thực.
