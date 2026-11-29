# ABR và timeline upload — 25/11/2026

Thực hiện theo nhận xét GVHD 22/11/2026: §1.2 (ABR, chế độ Tự động), §4.1 (tách các mốc của một upload, nối bằng job ID) và bộ đo B4.
Môi trường: VPS production `pipevid.quanh.top` (3 vCPU, 5,8 GB RAM, cùng máy với đợt đo 23/11). Tài khoản thử `timeline_…@bench.test`, xóa sau bằng `cleanup_bench_data.sh`.

## 1. Timeline một upload (clip 1080p 120 s → HLS 720p + 480p), 3 lần tuần tự

Lệnh: `bench/scripts/upload_timeline.sh media/test_1080p_120s.mp4 3 …`. Log: `2026-11-25_timeline/upload_timeline.log`, số liệu: `timeline.csv`.
Mọi mốc đều lấy trên cùng một máy (client curl, PostgreSQL, log worker đều chạy trên VPS), nên không lệch đồng hồ.

| Mốc (tính từ lúc client gửi confirm-upload) | Lần 1 | Lần 2 | Lần 3 |
|---|---|---|---|
| API trả lời confirm-upload | 30 ms | 19 ms | 22 ms |
| Job được publish lên NATS (`job_published_at`) | 23 ms | 14 ms | 17 ms |
| Worker nhận job (log, cùng job ID) | 23 ms | 14 ms | 17 ms |
| FFmpeg bắt đầu (log) | 219 ms | 210 ms | 224 ms |
| Backend áp dụng webhook COMPLETED (`transcode_completed_at`) | 108,05 s | 108,20 s | 108,10 s |
| Client thấy `status=complete` (hỏi mỗi 1 s) | 108,33 s | 108,32 s | 108,33 s |
| Khung hình đầu tiên chạy trên trình duyệt (mục 2, mạng đầy đủ) | khoảng 3,0 s sau khi mở trang | — | — |

Cách đọc:
- Có hai nhóm thời gian: API trả lời trong **19–30 ms**, còn video phát được sau **khoảng 108 s**. Đây đúng là điều hàng đợi tạo ra: API không chờ FFmpeg.
- Hàng đợi trống nên job được nhận gần như ngay khi publish (chờ queue khoảng 0 ms). Khi có nhiều job, thời gian chờ queue tăng (xem Bảng 3.6 B1).
- **Giới hạn của log:** worker không ghi riêng thời điểm FFmpeg xong và thời điểm tải HLS lên MinIO. Khoảng 107,8–108,0 s giữa "FFmpeg bắt đầu" và "webhook được áp dụng" gồm: FFmpeg chạy, tải HLS lên MinIO, gửi webhook. Dòng log "Transcode job completed" của worker được ghi *sau* khi webhook trả 2xx (muộn hơn `transcode_completed_at` 3–5 ms), nên không dùng dòng này làm mốc "FFmpeg xong".
- Clip 120 s chuyển mã mất khoảng 108 s (0,9 lần thời lượng clip) với 2 rendition trên máy 3 vCPU.

## 2. ABR — chế độ Tự động khi đổi băng thông

Lệnh: `node bench/scripts/abr_check.js <video-id> …`. Trình duyệt Chrome chạy trên máy cá nhân, tải video từ VPS qua **Internet thật**. Băng thông được giới hạn bằng Chrome DevTools Protocol. Bằng chứng ABR là **URL segment thực tế được tải** (`v720p_…ts` / `v480p_…ts`), không phải nhãn trên menu.

### Lần chạy chính thức (lần 3) — `2026-11-25_abr/` — 3/3 PASS

| Pha | Điều kiện mạng | Segment tải về | Kết quả |
|---|---|---|---|
| A | 1.200 kbit/s ngay từ lúc mở trang | segment 0 thử ở 720p, sau đó 13/14 segment ở 480p | Hạ xuống 480p lúc 18,9 s |
| B | Trả lại không giới hạn | segment 13–22 ở 480p (đã xếp lịch), **segment 23–29 ở 720p** | Lên 720p lúc 70,2 s, **khoảng 1,6 s** sau khi trả băng thông |
| Căn segment | — | Cả hai playlist có 30 segment × 4 s, cắt tại cùng thời điểm | Đổi mức không lệch hình |

Khựng (sự kiện `waiting` → `playing`): **8 lần, tổng 15,97 s**:
- **11,15 s lúc khởi động:** hls.js bắt đầu ở mức đầu tiên trong master playlist (720p, khoảng 2,8 Mbit/s). Trên đường truyền 1,2 Mbit/s, segment đầu 4 s cần khoảng 9–10 s để tải. Vì vậy ở mạng chậm, khung hình đầu tiên xuất hiện sau **14,4 s**; ở mạng đầy đủ chỉ **3,0 s**.
- **4,09 s khi hạ xuống 480p:** trình phát bỏ buffer 720p và tải lại từ 480p.
- 6 lần ngắn 0,07–0,17 s: 480p (khoảng 1,0 Mbit/s cộng âm thanh) gần chạm giới hạn 1,2 Mbit/s nên buffer luôn sát mép.

### Hai lần chạy không dùng để kết luận (giữ log)

| Lần | Thư mục | Vì sao không hợp lệ |
|---|---|---|
| 1 | `2026-11-25_abr_run1_full_bw_first/` | Mở trang ở băng thông đầy đủ rồi mới bóp. hls.js đã tải **cả 30 segment (toàn bộ 120 s) trong khoảng 6 s đầu**, vì `maxBufferSize` mặc định 60 MB lớn hơn cả video (khoảng 42 MB ở 720p). Khi bóp không còn gì để tải: không đổi mức, cũng không khựng. Phát hiện này đúng về hành vi thực tế, nhưng không kiểm được ABR. |
| 2 | `2026-11-25_abr_run2_check_window_bug/` | Kết quả ABR giống lần 3, nhưng script đặt cửa sổ "chờ ổn định" 8 s, trong khi trình phát đổi mức chỉ sau 1,6 s, nên báo FAIL sai. Đã sửa script rồi chạy lại. |

### Kết luận và giới hạn

- ABR **có hoạt động**: trình phát tự hạ 720p→480p khi băng thông thấp và tự nâng lại khi băng thông đủ. Hai rendition căn segment đúng.
- Điểm yếu: trình phát **luôn bắt đầu ở 720p**, nên người xem trên mạng chậm phải chờ khoảng 14 s mới thấy hình và bị khựng hơn 11 s lúc đầu. Cách cải thiện (chưa làm): đặt `startLevel` của hls.js về mức thấp nhất, hoặc đặt 480p lên đầu master playlist.
- Với video ≤ 120 s ở mạng tốt, trình phát tải trước toàn bộ video nên mạng xấu đi giữa chừng không ảnh hưởng đến người xem.
- Chỉ đo một trình duyệt (Chrome) trên một đường mạng, băng thông giả lập bằng DevTools, chưa thử mạng di động thật. Mỗi kịch bản chính thức chạy 1 lần.

## 3. Live tối thiểu — nguồn phát là ffmpeg thay OBS (bằng chứng phụ)

Lệnh: `node bench/scripts/live_check.js …`. Nguồn phát là ffmpeg trong container trên VPS, đẩy RTMP với khóa phát thật của tài khoản thử. Người xem là Chrome không giao diện (khách, không đăng nhập) chạy trên máy cá nhân, xem qua Internet. Log: `2026-11-25_live_ffmpeg/live_check.log` (khóa phát và secret đã được che), ảnh `live_1…4.png`. **8/8 PASS.**

| Bước | Kết quả |
|---|---|
| 1. Bắt đầu phát | SRS gọi `on_publish`, backend xác thực khóa (`/v1/live/auth` → 200), kênh chuyển `is_live=true` sau khoảng 1 s và xuất hiện trong danh sách đang phát |
| 2. Người xem ở trình duyệt khác | Nhận HLS live; `currentTime` tăng 3,2 → 13,1 s trong 10 s; 9 yêu cầu playlist/segment |
| 3. Ngắt nguồn 15 s rồi phát lại | Sau 15 s ngắt, kênh **vẫn** `is_live=true` (đang trong thời gian chờ kết nối lại). Phát lại thì backend nhận lại; người xem **tự xem tiếp không cần tải lại trang** (5,8 → 15,6 s) |
| 4. Kết thúc buổi phát | `POST /studio/live/end` → 200; kênh hết trạng thái đang phát; lịch sử có **một** phiên dài 60 s (lần ngắt 15 s không tách thành phiên mới) kèm `replay_video_id` từ bản ghi DVR |

Giới hạn: nguồn phát là ffmpeg, không phải OBS. GVHD yêu cầu kịch bản OBS → SRS → người xem, nên sinh viên vẫn cần tự phát bằng OBS và quay màn hình. Kết quả này chỉ chứng minh đường RTMP → SRS → backend → HLS → trình duyệt hoạt động. Chưa đo độ trễ live (phần mở rộng, không bắt buộc).
