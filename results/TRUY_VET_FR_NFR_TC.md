# Bảng truy vết yêu cầu → ca kiểm thử → kết quả → chứng cứ

Theo yêu cầu GVHD (nhận xét 22/11/2026, §2 và danh sách hồ sơ nộp). Cập nhật 25/11/2026.
Đường dẫn chứng cứ tính từ thư mục gốc repo; `VPS2/` = `bench/results/2026-11-23_vps2/`.

Quy ước cột **Loại chứng cứ**:
- **Tự động**: script chạy lại được, có log PASS/FAIL.
- **Đo**: số đo thực nghiệm, có dữ liệu thô.
- **Thủ công**: sinh viên tự thao tác trên trình duyệt, có ảnh chụp. GVHD coi loại này là tự kiểm, chưa phải xác nhận độc lập.

## 1. Yêu cầu chức năng (Bảng 2.1)

| Yêu cầu | Ca kiểm thử | Kết quả | Loại chứng cứ | Chứng cứ |
|---|---|---|---|---|
| FR-01 Tài khoản (đăng ký, đăng nhập, đăng xuất) | TC-01, TC-02, TC-03 | Đạt | Thủ công + Tự động | Hình 3.2; `VPS2/A2_api_acceptance_after_fix.log` (đăng ký → 201; TC-03: logout → 204, refresh bằng token đã đăng xuất → 401) |
| FR-02 Hồ sơ, sở thích | TC-04, TC-05, TC-14 | Đạt | Tự động + Thủ công | `A2_api_acceptance_after_fix.log` (TC-04, TC-05); Hình 3.3, 3.10–3.12 |
| FR-03 Khám phá (danh sách, tìm kiếm, Reels, kênh) | TC-06, TC-07, TC-08, TC-09 | Đạt | Thủ công | Hình 3.4–3.7 |
| FR-04 Phát VOD có kiểm quyền | TC-11; A: U1–U2, P1–P8; F1 | Đạt | Tự động + Thủ công | Hình 3.8; `A2_api_acceptance_after_fix.log` (unlisted/private, chặn tải thẳng HLS); `VPS2/F1b_e2e_transcode_after_fix.log` (2 rendition, segment tải được) |
| FR-04 Phát thích ứng (ABR, chế độ Tự động) | B4 – ABR | Đạt 3/3 (có khựng 11 s lúc khởi động ở mạng chậm) | Đo | `bench/results/2026-11-25_abr/`, `GIAI_THICH_ABR_TIMELINE_25_11_2026.md` |
| FR-05 Upload, tạo job chuyển mã | TC-23; F1; F4; B1; timeline | Đạt | Tự động + Đo | Hình 3.18; `F1b_e2e_transcode_after_fix.log` 29/29; `VPS2/F4_enqueue_gap.log` 11/11; `VPS2/bench-20261123/` (B1); `bench/results/2026-11-25_timeline/` |
| FR-06 Studio (danh sách, sửa, xóa) | TC-22, TC-24, TC-25 | Đạt | Thủ công + Tự động | Hình 3.17; `A2_api_acceptance_after_fix.log` (TC-24/25: B sửa/xóa video của A → 403, DB không đổi; xóa gỡ tệp gốc và HLS khỏi MinIO) |
| FR-07 Tương tác VOD (thích, bình luận, lưu) | TC-12, TC-13 | Đạt | Thủ công | Hình 3.8, 3.9, 3.12 |
| FR-08 Theo dõi, thông báo | TC-15, TC-16 | Đạt | Thủ công | Hình 3.11, 3.13 |
| FR-09 Live (cấu hình, xác thực nguồn, phiên) | TC-10, TC-19, TC-20; live_check | Đạt | Thủ công + Tự động | Hình 3.14, 3.15; `bench/results/2026-11-25_live_ffmpeg/live_check.log` 8/8 (nguồn ffmpeg: bắt đầu → người xem khác → ngắt 15 s/nối lại → kết thúc). **Còn thiếu**: quay lại với OBS thật (GVHD §1.5) |
| FR-10 Tương tác live (chat, tim) | TC-17, TC-18 | Đạt | Thủ công + Đo | Hình 3.14; `bench/results/2026-11-25_live_events_vps/` (VPS, 3 lần, sai số 0); `LIVE_EVENTS_21_10_2026.md` (local, có kịch bản live-agg dừng giữa chừng) |
| FR-11 Replay theo phiên | TC-21 | Đạt | Thủ công | Hình 3.16 |
| FR-12 Tiến trình xem | (không có ca riêng trong Bảng 3.4) | Chưa có ca riêng | — | Hình 3.10 chỉ hiện lịch sử xem; chưa có ca kiểm tra tự tua lại |
| FR-13 Bài đăng | (không có ca) | Ngoài phạm vi MVP | — | Đánh dấu "Bổ sung" ở Bảng 2.1 |

## 2. Yêu cầu phi chức năng (Bảng 2.2)

| Yêu cầu | Ca kiểm thử / bộ đo | Kết quả | Chứng cứ |
|---|---|---|---|
| NFR-01 Confirm-upload p95 ≤ 500 ms tại lô 20 job | B1 (3 lần, 23/11 + chạy lại 25/11) | Đạt: 14,5 ms (chuỗi N = 200); 30,7–129,2 ms ở ba lô 20 job | `VPS2/bench-20261123/b1_confirm_series.jsonl`, `b1_queue.jsonl`, `b1_sync.jsonl`; `VPS2/bench-rerun-20261125/`; Bảng 3.5, 3.11 |
| NFR-02 Lượt xem 1.000 req/s, báo p95/lỗi/dropped/sai số | B2 (3 lần) + bộ lượt trùng | Sai số 0, 0 lỗi; không giữ đủ 1.000 req/s (Redis 808,6–855,1; ghi trực tiếp 575,5–590,9) | `VPS2/bench-20261123/b2_summary_corrected.json`, `k6_*.json`; Bảng 3.8, 3.9 |
| NFR-03 10 webhook song song cùng khóa áp dụng 1 lần | F1 | Đạt: 1 áp dụng, 9 trùng, 1 dòng processed_webhooks | `VPS2/F1b_e2e_transcode_after_fix.log` |
| NFR-04 Phục hồi sau giao lại / sập | F2, F3, F4, F5/F6 | Đạt sau sửa: 14/14, 14/14, 11/11, 17/17 (lần đầu có lỗi, giữ log) | `VPS2/F2_*.log`, `F3*_nats_outage*.log`, `F4_enqueue_gap.log`, `F5F6_viewsync_crash_*.log`; Bảng 3.15 |
| NFR-05 Kiểm soát truy cập | A: G1–G8, P1–P7, TC-24/25 (người khác); UI | Đạt ở API người dùng và giao diện khách (51/51; 21/21). **Chưa có ca** "user thường gọi API admin" | `A2_api_acceptance_after_fix.log`; `VPS2/ui_after/ui_guest_check.log`; Bảng 3.14, 3.16 |
| NFR-06 Bảo vệ webhook | go test webhooksig + middleware; F1 | Đạt: 7/7 chữ ký sai/hết hạn/tương lai bị từ chối; khóa không khớp → 400 | `backend/pkg/webhooksig/webhooksig_test.go` (chạy 21/11/2026); `F1b_e2e_transcode_after_fix.log` |
| NFR-07 Vận hành (log gắn job/session) | Timeline upload nối log theo job ID | Đạt | `bench/results/2026-11-25_timeline/upload_timeline.log` |

## 3. Bộ đo B4 (GVHD §4.1)

| Hạng mục | Trạng thái | Chứng cứ |
|---|---|---|
| Chọn tay 720p/480p | Đạt (thủ công) | Hình 3.8 |
| Tự động (ABR) khi đổi băng thông | Đạt: hạ 480p khi 1.200 kbit/s, lên 720p sau 1,6 s khi trả băng thông; 2 rendition căn 30/30 segment; khựng 15,97 s (11,15 s lúc khởi động) | `bench/results/2026-11-25_abr/` (2 lần chạy lỗi giữ trong `…_run1_…`, `…_run2_…`) |
| Live tối thiểu, nguồn ffmpeg | Đạt 8/8 | `bench/results/2026-11-25_live_ffmpeg/` |
| Live tối thiểu với OBS thật | **Chưa làm**: sinh viên cần tự phát bằng OBS | — |

## 4. Khoảng trống còn lại (ghi thẳng, không tính là đạt)

1. Không có ca kiểm thử API admin cho NFR-05.
2. FR-12 (tự tua lại vị trí xem) chưa có ca riêng.
3. 19/25 ca trong Bảng 3.4 dựa trên thao tác thủ công và ảnh chụp; chỉ TC-03/04/05/24/25 và các phần quyền truy cập có log tự động.
4. Live mới có chứng cứ với nguồn ffmpeg; chưa có bản quay với OBS thật.
