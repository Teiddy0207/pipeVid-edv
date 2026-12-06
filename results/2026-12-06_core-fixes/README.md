# PipeVid — Regression hai lỗi cuối trước triển khai

Kiểm thử ngày 06/12/2026 trên bản sửa local. Backend Go, Next.js, PostgreSQL, Redis, NATS, MinIO và SRS chạy trên một máy trong môi trường cô lập. Chrome và OBS Studio kết nối qua loopback. Tài khoản và media là fixture tổng hợp. Thời gian có hậu tố `Z` trong log dùng UTC.

| Ca | Trạng thái local | Kết quả |
|---|---|---|
| T04 | PASS | GET, reset và Studio cùng trả `rtmp://127.0.0.1:11935/live`. OBS kết nối bằng đúng địa chỉ API, Chrome phát HLS và phiên phát kết thúc bình thường. |
| T06 | PASS | 5/5 lượt được ghi nhận và cập nhật trên Chrome. Cận trên đến DOM cao nhất 211 ms, đến cơ hội vẽ cao nhất 379 ms. Kết nối lại giữ tổng 5. Chuyển video hiển thị tổng riêng là 3, quay lại video ban đầu hiển thị 5. |

- [Báo cáo chi tiết](TEST_RESULTS.md)
- [Diff backend](backend.patch), [diff frontend](frontend.patch) và [diff cấu hình triển khai](deployment-config.patch)
- [Mốc mã nguồn và môi trường build](environment.log)
- [Minh chứng gốc tại commit 7e2045d](../2026-12-06_core-final/TEST_RESULTS.md)

Đây là kết quả để duyệt trước triển khai. Cần xác nhận lại T04 và T06 trên VPS sau khi lên phiên bản mới.
