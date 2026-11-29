# Thí nghiệm số worker (B4, Bảng 3.7) trên VPS — 25/11/2026

Lệnh: `bash bench/scripts/run_b4_docker.sh` (từ /opt/pipevid). 1 / 2 / 3 worker × 1 / 5 / 20 job × 3 lần, clip 1080p 30 s → HLS 720p + 480p.
- Tải đi qua backend đo riêng `bench-q` (cùng image 0.0.16, tắt giới hạn tần suất, 127.0.0.1:18081).
- Worker: container `bench-worker-i` cùng image `pipevid-transcode-worker:0.0.2` và biến môi trường với worker thật, mỗi container `--cpus 2.0` (như worker thật), `MAX_ACK_PENDING` = số worker. Worker thật tạm dừng trong lúc đo và được bật lại khi xong.
- Số đo từ `pipebench transcode` (T2 lấy từ mốc thời gian trong DB; CPU/RAM toàn máy; RSS FFmpeg cộng các tiến trình) và `docker_stats.csv`.

Lần lỗi: 4/27 lần đo đầu lỗi phía công cụ (`EOF` khi gọi upload-url — dùng lại kết nối keep-alive máy chủ đã đóng trong 20 s nghỉ giữa các lần): lần 1 3w×20, lần 3 1w×5, 1w×20, 2w×20 (log trong `run.log`, `b4.stderr`). `pipebench` được sửa (`IdleConnTimeout` 5 s + gửi lại một lần khi EOF) rồi chạy lại 4 cấu hình đó: `../2026-11-25_b4_vps_rerun/` (3w×20 lần 1, bản cũ của công cụ, không lỗi) và `../2026-11-25_b4_vps_rerun2/` (3 cấu hình lần 3, bản đã sửa).

Tổng hợp (khoảng nhỏ nhất–lớn nhất của 3 lần, lệnh `python3 bench/scripts/agg_b4.py bench/results/2026-11-25_b4_vps bench/results/2026-11-25_b4_vps_rerun bench/results/2026-11-25_b4_vps_rerun2`): xem Bảng 3.7 trong quyển. Ý chính: 1→2 worker tăng thông lượng ~34 % (20 job), 2→3 worker không tăng (CPU máy 99–100 %), mỗi FFmpeg song song ~300 MB RAM; CPU container API ≤ 19 %. Các cột CPU/RAM theo từng container trong `docker_stats.csv` lấy mẫu thưa (mỗi vòng `docker stats` mất vài giây) nên không đưa vào bảng.
