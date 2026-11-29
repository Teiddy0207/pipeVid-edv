# Kịch bản lỗi chạy lại trên VPS — 25/11/2026

Lệnh: `bash bench/scripts/run_faults_vps.sh 3` (trên VPS, từ /opt/pipevid). Image: backend 0.0.16, live-agg 0.0.1, transcode-worker 0.0.2 (xem `00_setup.txt`). Trước đây ba kịch bản này chỉ chạy trên máy cá nhân (live-agg 21/10, chữ ký và DLQ bằng go test 21/11).

## L. live-agg chết sau COMMIT, trước XACK — 3 lần, đều đạt

Mỗi lần: dừng live-agg thật; chạy một container live-agg cùng image, bật `LIVE_AGG_FAULT_EXIT_BEFORE_ACK=true`; gửi 200 chat + 2.000 tim (4 tài khoản) qua backend đo riêng (cổng nội bộ 18082, tắt giới hạn tần suất); bật lại live-agg thật.

| Lần | Worker lỗi | Tổng khi khớp lần đầu | live-agg thật sau ~30 s | Tổng đọc lại sau khi nhận lại (`L_postcheck.log`) |
|---|---|---|---|---|
| 1 | Ghi 1 entry rồi thoát (mã 3) sau 3 s | 2.000 tim / 200 chat / 4 người | `reclaimed pending entries: 1` → `skipped already-applied entries, duplicates: 1` | 2.000 / 200 / 4 |
| 2 | như trên | 2.000 / 200 / 4 | như trên | 2.000 / 200 / 4 |
| 3 | như trên | 2.000 / 200 / 4 | như trên | 2.000 / 200 / 4 |

Entry đã được ghi vào DB nhưng chưa XACK sẽ được live-agg thật nhận lại sau `claim_idle` 30 s. Entry này được nhận ra là đã áp dụng và bị bỏ qua, nên **không có lượt nào bị đếm hai lần**, kể cả sau khi đã nhận lại.

## S. Chữ ký webhook trên backend đang triển khai — 6/6 bị từ chối

`S_webhook_signature.log`: chữ ký đúng → 404 (đã qua bước kiểm chữ ký; video giả không tồn tại). Sai khóa bí mật, sửa nội dung sau khi ký, thiếu header, dấu thời gian cũ 10 phút (phát lại), dấu thời gian trước 10 phút, dấu thời gian không hợp lệ → đều **401**.

## D. DLQ đầu-cuối — đạt, có một phát hiện

`D_dlq.log`: tải lên 2 MB dữ liệu ngẫu nhiên dưới tên clip.mp4.
- Worker thử 3 lần lúc 0 s, 10 s, 40 s (ffprobe lỗi; chờ 10 s rồi 30 s giữa các lần). Lần 3 ghi `dead-lettering`.
- Backend nhận thông điệp DLQ và chuyển video sang `failed` **41 s** sau khi xác nhận tải lên. Trong `processed_webhooks` có khóa `<job>:FAILED`; khóa này do DLQ handler tạo, vì cả 3 webhook worker gửi đều là PROCESSING.
- **Phát hiện:** chủ kênh **không nhận được mục nào trong Thông báo** (danh sách trống). Khi video lỗi, backend chỉ đẩy sự kiện trạng thái `failed` tới trang Studio đang mở (WebSocket/SSE); thông báo lưu lại chỉ được tạo khi video công khai chuyển mã xong. Nếu chủ kênh không mở Studio thì sẽ không biết video bị lỗi cho tới lần vào lại.
