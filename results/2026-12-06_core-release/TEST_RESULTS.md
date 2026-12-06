# PipeVid — Kết quả sau triển khai backend 0.0.18 và frontend 0.0.21

## Triển khai

Komodo cập nhật riêng dịch vụ `app` và `frontend` ngày 06/12/2026. Đặt `RTMP_SERVER_URL=rtmp://pipevid.quanh.top:1935/live` trong cấu hình chính thức của stack. Hai image được build từ commit đã duyệt và đẩy lên GHCR. Credential Docker trên máy build trả HTTP 403 ngay cả với tag cũ. Việc publish sau đó thành công bằng cấu hình Docker đã có của Komodo Periphery và cùng registry. Kiểm tra `/version` và `/healthz` sau khi triển khai hoàn tất. Tám container khác giữ nguyên ID, gồm SRS, worker chuyển mã, PostgreSQL, Redis và MinIO. [Publish](registry-publish.log) · [Rollout](komodo-release.log) · [Phiên bản](vps-after.log) · [Phạm vi](container-scope.log)

Bản rollback của cấu hình Komodo, Compose và env cũ lưu trên VPS với quyền chỉ root. Hai image backend 0.0.17 và frontend 0.0.20 còn trong cache. Minh chứng đính kèm chỉ có đường dẫn bản sao, tên image, SHA và dữ liệu trạng thái. [Mốc rollback](rollback-baseline.log) · [Digest image rollback](rollback-images.log)

## T04 — OBS dùng đúng URL API cấp · PASS

- GET cấu hình và POST reset khóa đều trả HTTP 200 và cùng trả `rtmp://pipevid.quanh.top:1935/live`. Studio hiển thị đúng URL, khóa được che khi chụp ảnh.
- OBS Studio 32.2.0 kết nối bằng đúng URL và khóa mới từ API, buổi phát lên `is_live=true`. Chrome có hình 640×360, `currentTime` tới 1,196 s, `readyState=4`, có hai playlist và hai segment HTTP 200.
- OBS dừng bình thường lúc 13:17:38 +07:00, API báo offline sau khoảng chờ nối lại lúc 13:18:09.

[Nhật ký T04](T04.jsonl) · [Studio](T04-studio.png) · [Chrome phát HLS](T04-chrome-hls.png)

## T06 — View Counter sau ghi nhận

- Năm tài khoản thử riêng trên VPS đăng nhập, xem clip HLS tổng hợp 50 giây và gửi vé xem sau ít nhất 10 giây phát thực. Một Chrome đứng yên ở trang xem và tắt tự phát tiếp trong quá trình đo. Tab quan sát lấy cập nhật của WebSocket. Bộ đo chặn riêng cấp vé của tab quan sát để tránh cộng thêm lượt.
- Cả năm POST trả HTTP 200 với `recorded=true`, tổng tăng 0 → 5. Node và Chrome nhận đủ năm frame. DOM khớp đủ năm lượt, 0 lượt bị từ chối. API chi tiết và DOM cuối cùng đều trả 5. Một lượt chủ động ngắt WebSocket trên Chrome đã nhận snapshot 5 sau 1.131 ms, bộ đếm giữ 5 trong lần kết nối lại.
- Dùng hai mốc. `frame.ts` nằm sau khi backend ghi nhận và trước khi publish. Cận trên sau ghi nhận lấy thời gian từ trước lúc gửi POST hợp lệ đến khi DOM đổi, cộng 2 ms để tính độ phân giải đồng hồ. Đo thêm cơ hội vẽ ở lần `requestAnimationFrame` thứ hai. Các mốc đều sau thời gian xem tối thiểu.
- Máy thử chạy Node và Chrome. Đồng hồ VPS được kiểm riêng bằng SSH trước và sau. RTT ngắn nhất 27/31 ms, khoảng VPS trừ máy thử [−19, +14] ms, trung điểm −2,5 ms. Chỉ các số đo từ `frame.ts` cần hiệu chỉnh này. [Đồng hồ](T06-clock.jsonl)

| Lượt | Tổng | Node WS từ publish (ms) | Chrome WS từ publish (ms) | DOM từ publish (ms) | Cận trên đến DOM (ms) | Cận trên đến cơ hội vẽ (ms) |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 50,5 | 51,5 | 56,5 | 86 | 455 |
| 2 | 2 | 244,5 | 245,5 | 249,5 | 280 | 298 |
| 3 | 3 | 24,5 | 32,5 | 48,5 | 72 | 705 |
| 4 | 4 | 78,5 | 79,5 | 83,5 | 110 | 120 |
| 5 | 5 | 129,5 | 137,5 | 142,5 | 167 | 362 |
| **Min / trung vị / max** | | **24,5 / 78,5 / 244,5** | **32,5 / 79,5 / 245,5** | **48,5 / 83,5 / 249,5** | **72 / 110 / 280** | **120 / 362 / 705** |

**PASS 5/5 trên VPS.** Sau đo, chuyển clip thử về `unlisted`. PUT cập nhật visibility trả số từ dòng PostgreSQL đang là 3. GET chi tiết sau đó cộng phần còn chờ đồng bộ từ Redis và xác nhận tổng 5. [CSV từng lượt](T06-latency.csv) · [Nhật ký T06](T06.jsonl) · [Tổng hợp](T06-summary.json) · [Ảnh cuối](T06-counter-after.png) · [Fixture](fixtures.jsonl)

## Dùng trong báo cáo tốt nghiệp

- Ghi T04 PASS trên backend 0.0.18 và frontend 0.0.21. API và Studio cùng dùng địa chỉ RTMP cấu hình, OBS phát và Chrome xem được trên VPS.
- Ghi T06 PASS 5/5 trong đợt xác nhận. Cận trên DOM cao nhất 280 ms, đến cơ hội vẽ cao nhất 705 ms, API khớp tổng 5. Đối chiếu reconnect tại môi trường triển khai với ca đổi video và metadata đến muộn ở [regression cô lập](../2026-12-06_core-fixes/TEST_RESULTS.md).
- Giữ nguyên số liệu các phép thử trước trong bối cảnh phiên bản tương ứng. Đợt này kiểm lại T04 và T06.
