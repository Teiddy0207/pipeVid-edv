# PipeVid — Kiểm thử cuối trước khi nộp đồ án

Đợt kiểm ngày 06/12/2026 theo giờ Việt Nam (UTC+07:00). API công khai và giao diện được thử tại `pipevid.quanh.top`, media VOD tại `media.quanh.top`. Đọc tag/digest của container đang chạy trên VPS qua SSH trước các ca chức năng. VPS có 3 vCPU, 5,8 GiB RAM theo [hồ sơ môi trường](../2026-12-04_core/moi-truong-vps.log). Một máy kiểm thử riêng chạy Chrome 158.0.8127.88, OBS Studio 32.2.0, Node.js 24.22.1 và ffmpeg/ffprobe. PostgreSQL VPS trả phiên bản 18.4. Lượt T02 cô lập dùng `postgres:18.4-alpine` và MinIO `RELEASE.2025-01-20T14-49-07Z`.

| Thành phần | Tag đang chạy | Commit bản build đối chiếu | Digest SHA-256 |
|---|---|---|---|
| Backend | 0.0.17 | `a2a21d385891` | `b434d2161886497feb7a7cee5cc2f0194e48b5b86209f60c081086f66ab2b7d4` |
| Frontend | 0.0.20 | `8be1c87250fb` | `f3dc39350e8395f526609e0a583cc898b4331a948af3d3be335608d8a6a0dca7` |
| Transcode worker | 0.0.3 | `1f91a3aff84e` | `ab088e9e38d982454fbbc253ade1ddb7b5626d601c1342379094c8256c7cf5f2` |

[Nhật ký phiên bản](environment.log) lúc 12:02:54 +07:00 ghi `/healthz` HTTP 200 và `/version` xác nhận backend 0.0.17, commit `a2a21d385891`. Commit frontend và worker được đối chiếu với mã nguồn local ở mốc build tương ứng. Digest của cả ba image trùng với lượt xác nhận lúc 08:03 và lần đọc cuối đợt thử lúc 12:23:55. [Xác nhận 08:03](../2026-12-06_core-deploy/core-vps.txt) · [Xác nhận cuối](environment-end.log) Log JSON có thể dùng hậu tố `Z` (UTC), kém 7 giờ so với giờ trong báo cáo.

| Ca | Trạng thái | Kết quả chính |
|---|---|---|
| T01 | PASS | 2/2 clip trả `0:12`, ảnh tự sinh hiển thị trong Studio, Chrome phát HLS. |
| T02 | PASS | VPS đếm 18 ứng viên. Fixture cô lập cập nhật ba ca hợp lệ, bảo toàn dữ liệu sẵn có, bỏ qua ca đủ dữ liệu và báo lỗi một ca thiếu segment. |
| T03 | PASS | Sau DELETE HTTP 200, sáu URL có chữ ký còn hạn trả 404, PostgreSQL và MinIO xác nhận đã dọn video thử. |
| T04 | FAIL | API trả host không phân giải được. Studio hiển thị đúng địa chỉ RTMP của VPS. |
| T05 | FAIL | Chrome phát tổng cộng 601,962 s với một lần khựng 87,7 ms. Đoạn liên tục dài nhất 381,192 s. |
| T06 | FAIL | 5/5 lượt hợp lệ tới WebSocket độc lập, 3/5 có bằng chứng UI trong 2.000 ms ở lượt chính. |

Chi tiết phương pháp, ảnh và kết quả dành cho báo cáo ở [TEST_RESULTS.md](TEST_RESULTS.md). Minh chứng của lượt này lưu local trong checkout evidence có remote `Teiddy0207/pipeVid-edv`. Các lượt trước để đối chiếu gồm [core 04/12](../2026-12-04_core/), [VPS 23/11](../2026-11-23_vps2/) và [B2 29/11](../2026-11-29_b2_remote/).
