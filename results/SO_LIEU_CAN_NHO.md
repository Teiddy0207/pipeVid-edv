# Số liệu cần nhớ khi bảo vệ — PipeVid

Nguồn: đợt đo 23/11/2026 trên VPS2. Chi tiết và dữ liệu thô ở `2026-11-23_vps2/GIAI_THICH_B1_B2_23_11_2026.md` (B1/B2) và `2026-11-23_vps2/GIAI_THICH_KET_QUA.md` (kiểm thử lỗi). Không nhớ số chính xác thì nói "em để ở Bảng 3.x", rồi giải thích **vì sao** số đó như vậy.

## 1. Máy và cách đo

| Thông số | Giá trị | Câu nói |
|---|---|---|
| Máy | 1 VPS, **3 vCPU, 5,8 GB RAM** | Bộ tạo tải chạy chung máy; em đã ghi là hạn chế |
| CPU cho chuyển mã | **2 vCPU**, như nhau cho hàng đợi và đồng bộ | Để so sánh công bằng |
| Video thử | 1080p, **30 s** (tối đa 120 s), clip tổng hợp | |
| Đầu ra | **720p + 480p**, HLS segment **4 s** | |
| Số lần đo | **3 lần mỗi cấu hình**, p95 luôn kèm N | |

## 2. B1 — Hàng đợi so với đồng bộ

| Số | Nghĩa |
|---|---|
| **14,5 ms** | p95 confirm-upload, hàng đợi, **N = 200** (chỉ tiêu ≤ 500 ms → đạt) |
| **≈ 31 ms** | p95 khi 20 người confirm cùng lúc (lần 1 là 129 ms, vẫn đạt) |
| **26 s / ≈ 133 s / 548–589 s** | Thời gian chờ trả lời của chế độ đồng bộ với 1 / 5 / 20 job (khoảng 9–10 phút) |
| **26–27 s** | Thời gian chuyển mã 1 clip 30 s |
| **≈ 2,2 job/phút** | Thông lượng **của cả hai**: hàng đợi không làm video xong sớm hơn |
| **≈ 500 s** | Thời gian chờ của job thứ 20 với 1 worker (≈ 19 × 26,5 s) |
| **5,7 / 5,8 GB** | RAM máy khi đồng bộ 20 job (20 FFmpeg cùng lúc). Hàng đợi chỉ cần ≈ 1,7 GB |
| **≈ 195 %** | CPU của FFmpeg (hết 2 vCPU); API 3 %, DB 3–4 %, NATS ≈ 0 → nút thắt là CPU |

> *"Hàng đợi giúp API trả lời trong vài chục ms thay vì vài phút, và giới hạn số FFmpeg chạy cùng lúc. Nó không làm video xem được sớm hơn vì cả hai đều bị giới hạn bởi CPU."*

## 3. B2 — Đếm lượt xem

| Số | Nghĩa |
|---|---|
| **0** | Sai số ở **mọi** lần hợp lệ, cả hai phương án. Ghi thẳng DB không mất lượt (UPDATE nguyên tử) |
| **14 ms so với 114–212 ms** | p95 ở 500 req/s: Redis so với ghi thẳng DB |
| **809–855 so với 576–591 req/s** | Tải đạt được ở mức đặt 1.000 req/s: Redis so với ghi thẳng DB. **Chưa phương án nào đạt 1.000** |
| **≈ 100 %** | CPU đỉnh của PostgreSQL khi ghi thẳng ở 1.000 req/s (các lệnh chờ khóa dòng) |
| **50–72 s** | Độ trễ trước khi PostgreSQL có đủ số lượt (view-sync chạy mỗi 2 phút). Tổng người xem thấy vẫn đúng ngay |
| **5.000 → 1.000** | Bộ lượt trùng: 1.000 cặp × 5 lần gửi → chỉ 1.000 lượt được tính, 4.000 bị chặn |

> *"Redis không làm đếm chính xác hơn. Nó giúp phục vụ nhiều hơn khoảng 40 % ở 1.000 req/s và giữ độ trễ thấp ở 500 req/s; đổi lại DB cập nhật trễ tối đa 2 phút. Ở 1.000 req/s cả máy đã cạn CPU vì bộ tạo tải chạy chung."*

## 4. Tham số thiết kế

| Tham số | Giá trị | Lý do |
|---|---|---|
| Vé xem | xem **≥ 10 s** mới tính | Chống F5 hoặc bot; tính theo đồng hồ máy chủ |
| Chống trùng | **1 lượt / người / video / 60 s** | Tải lại trang không làm tăng lượt |
| Khách | **10 lượt / IP / giờ** | Khách không có tài khoản |
| view-sync | **2 phút** | Cân bằng số lần ghi DB và độ trễ |
| NATS AckWait | **60 s** | Worker chết thì job được giao lại sau 60 s |
| Publish NATS | thời hạn **5 s** | NATS sập thì API trả 503 sau ≈ 5 s |
| Vòng đối soát | quét **15 s**, xử lý job quá **30 s** | Phục hồi khi API chết giữa ghi DB và publish |
| Access token | **1 giờ** | Sau khi đăng xuất vẫn dùng được đến khi hết hạn: giới hạn đã biết |

## 5. Kiểm thử lỗi — nên chủ động nói

| Số | Nghĩa |
|---|---|
| **6 lỗi thật** tìm ra và sửa ngày 23/11 | Lộ HLS của video riêng tư; xóa video không xóa tệp; backend mất kết nối NATS vĩnh viễn; job kẹt khi API chết giữa chừng; lượt xem hiển thị lệch; trang không chặn khách |
| **43/47 → 51/51** | Kiểm thử chấp nhận API, trước và sau khi sửa |
| **10 webhook trùng → 1 được áp dụng** | Idempotency |
| **attempt 2 → no-op** | Worker chết trước ACK: job được giao lại nhưng không ghi trùng |
| **137 s → 5,5 s** | Thời gian trả 503 khi NATS sập, trước và sau khi sửa |
| **4/4 job sống sót** | Khi khởi động lại NATS lúc đang có job chờ |
| **57 s** | Vòng đối soát tự publish lại job bị kẹt |
| **lệch 50 → 0** | Tổng lượt xem hiển thị khi view-sync chết sau commit |

## 6. Phải nói thật trước khi bị hỏi

1. Bộ tạo tải chạy chung máy với hệ thống.
2. Có lần đo lỗi, nhiễu, phải loại hoặc tính lại; tất cả đều giữ log, và 3 lần bị loại đã **chạy lại ngày 25/11**:
   - B1 hàng đợi lần 1 với 5 job lỗi EOF phía client → chạy lại 5/5, p95 38 ms;
   - B1 đồng bộ lần 2 với 20 job bị nhiễu vì em phát live trong lúc đo → chạy lại 589 s (máy hôm đó chậm hơn khoảng 6–7 %);
   - B2 ghi thẳng DB, lần trùng thứ 3 bị loại vì token hết hạn → chạy lại 1.000/5.000, sai số 0;
   - B2 có 4 tag bị trùng log với lần chạy thử → đã tính lại từ log từng request.
3. Giới hạn đã biết:
   - link HLS đã cấp còn dùng được đến hạn sau khi video chuyển sang riêng tư;
   - access token còn hiệu lực đến 1 giờ sau khi đăng xuất;
   - clip thử là clip tổng hợp;
   - chưa đo qua Internet thật.
