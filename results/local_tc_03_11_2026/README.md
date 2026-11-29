# Kết quả kiểm thử chức năng — môi trường local, 03/11/2026

Phiên riêng, cùng ngày với đợt đo tải chính thức trên VPS (`KET_QUA_DO_VPS_03_11_2026.md`), nhưng chạy trên máy local với `backend/docker-compose.yml` (db/nats/redis/minio) và backend/worker chạy host bằng `go run`/`worker_local.sh` — **không** dùng `BENCHMARK_MODE`, để giữ đúng hành vi mặc định (vé xem tối thiểu 10s, trần view theo IP) khi kiểm tra tính đúng.

Mục đích: chạy các ca kiểm thử trong Bảng 3.3 (`docs/do-an/phan/04-xay-dung-danh-gia.md`) không cần trình duyệt/OBS, bổ sung cho 5 ca đã chạy trên VPS (TC-08/09/10/11/21).

## Kết quả

| Ca | Script/lệnh | Kết quả | Log |
| --- | --- | --- | --- |
| TC-06 | `bench/scripts/e2e_transcode.sh` | 29/29 PASS | `e2e_transcode.log` |
| TC-08, TC-09, TC-10 | `bench/scripts/e2e_transcode.sh` | 29/29 PASS | `e2e_transcode.log` |
| TC-11 | `bench/scripts/idempotency_redelivery.sh` | 13/13 PASS | `idempotency_redelivery.log` |
| TC-07 | `VIDEO=<clip dọc, không audio> bench/scripts/e2e_transcode.sh` | PASS theo xác minh thủ công (xem dưới) | `e2e_transcode_vertical_noaudio.log` |
| TC-12 | `curl POST /v1/videos/{id}/view-session` rồi `POST /v1/videos/{id}/views` trước/sau 10s | PASS | xem dưới |
| TC-13 | hai lần `view-session` + `views` cùng IP/User-Agent trong 60s | PASS | xem dưới |

## TC-07 — chi tiết

Clip thử: tổng hợp bằng `ffmpeg testsrc2`, 608×1080 (dọc), không có track audio, 8 giây — không có sẵn trong `bench/media/`, tạo riêng cho ca này (không phải dữ liệu người dùng thật).

`e2e_transcode_vertical_noaudio.log` báo FAIL ở hai bước `720p variant present` / `480p variant present` vì script so khớp cứng `RESOLUTION=1280x720` và `RESOLUTION=854x480` (độ phân giải ngang). Với nguồn dọc, worker tạo đúng 2 rendition theo chiều cao, giữ tỷ lệ khung hình gốc, đặt tên có tiền tố `v`:

```
curl http://localhost:9000/hls-streams/videos/2cdefb8b-647e-4500-a7f0-cb33c8cbbfab/master.m3u8
#EXTM3U
#EXT-X-VERSION:6
#EXT-X-STREAM-INF:BANDWIDTH=2955736,AVERAGE-BANDWIDTH=2810976,RESOLUTION=406x720,CODECS="avc1.4d401e"
v720p.m3u8

#EXT-X-STREAM-INF:BANDWIDTH=1057312,AVERAGE-BANDWIDTH=1025352,RESOLUTION=270x480,CODECS="avc1.4d4015"
v480p.m3u8
```

608:1080 ≈ 406:720 ≈ 270:480 (cùng tỷ lệ ~0,5629) → tỷ lệ khung hình được giữ nguyên, không bị méo. Segment đầu của `v480p.m3u8` tải được (log). Kết luận: pipeline xử lý đúng nguồn dọc/không audio; thất bại trong log là giới hạn của script kiểm thử chung (viết cho nguồn ngang), không phải lỗi hệ thống. T2 ghi trong log (151s) không phản ánh hiệu năng thật — worker bị dừng thủ công giữa hai ca kiểm thử khác và chỉ khởi động lại sau khi job đã nằm chờ trong queue; không dùng con số này cho mục đích đo hiệu năng.

## TC-12 / TC-13 — chi tiết

Video dùng để kiểm tra: `e49ff5c4-32fe-4323-a87d-a8651f8c798e` (clip có sẵn, đã complete/public trong DB local).

```
# TC-12: redeem trước thời gian tối thiểu (10s)
POST /v1/videos/{id}/view-session        → {"ticket":"e05b4412...","min_watch_seconds":10}
POST /v1/videos/{id}/views  (ngay lập tức) → HTTP 425 (Too Early)
... chờ 11s ...
POST /v1/videos/{id}/views  (cùng ticket)  → HTTP 200 {"recorded":true,"total_views":1}

# TC-13: cùng danh tính (IP + User-Agent) trong 60 giây kể từ lượt xem trước
POST /v1/videos/{id}/view-session        → {"ticket":"58df1506...","min_watch_seconds":10}
... chờ 10s (đủ điều kiện tối thiểu) ...
POST /v1/videos/{id}/views  (cùng IP/UA)  → HTTP 200 {"recorded":false,"total_views":1}
```

`recorded:false` và `total_views` không tăng xác nhận đúng chiến lược chống trùng view 1 view/người/video/60 giây, định danh bằng IP + User-Agent (đúng mô tả ở `backend/internal/controller/restapi/v1/video.go`, hằng số `entity.MinWatchForView = 10s`).

## Giới hạn

Chưa chạy: TC-01–05, TC-14–20, TC-22–24 (cần đăng nhập giao diện, OBS, thao tác trình duyệt thật) — xem `docs/do-an/PHIEN_LAM_VIEC_VA_WALKTHROUGH.md` walkthrough A–D. Môi trường local không đại diện cho cấu hình phần cứng VPS; không dùng kết quả ở đây để thay số đo hiệu năng trong Bảng 3.4–3.6.
