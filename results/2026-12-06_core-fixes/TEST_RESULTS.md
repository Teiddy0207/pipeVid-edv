# PipeVid — Kết quả sửa và kiểm thử T04, T06

Ngày 06/12/2026, giờ Việt Nam (UTC+07:00). Đối chiếu hai lỗi tại commit evidence `7e2045d08acf210ac190b598c14af3fb2be0bc6e`. Bản kiểm thử gồm working diff áp dụng trên backend `a2a21d385891` và frontend `8be1c87250fb`. Các SHA của diff và thông tin build được ghi trong [environment.log](environment.log).

| Hạng mục | Trạng thái | Bằng chứng |
|---|---|---|
| Unit test Go | PASS | 32 package có test thành công, gồm các ca URL RTMP trong use case livestream. Suite HTTP/gRPC/RMQ/NATS integration riêng cần môi trường riêng và nằm ngoài lượt unit test. [Go test](backend-unit.log) |
| Build backend | PASS | `CGO_ENABLED=0 go build -p 4 -tags migrate -o <qa-app> ./cmd/app`. Binary chạy được và trả `/version` trong fixture. [Go build](backend-build.log) |
| Unit test frontend | PASS | `node --test scripts/*.test.cjs`, 33/33. Gồm stale snapshot, remount và phân tách tổng theo ID video. [Node test](frontend-unit.log) |
| Build và TypeScript frontend | PASS | `npm run build` tạo Next.js 16.3.0 standalone. `tsc --noEmit --incremental false` thành công. [Build](frontend-build.log) · [TypeScript](frontend-typecheck.log) |
| Docker Compose | PASS | Render cấu hình dev và ba bản mẫu production. Dev mặc định loopback. Production lấy `RTMP_SERVER_URL`. Công cụ sinh env giữ cách gọi cũ và hỗ trợ override. [Compose](compose-validation.log) |
| T04 | PASS local | URL API và Studio trùng nhau, OBS kết nối và Chrome phát HLS. [Nhật ký T04](T04.jsonl) |
| T06 | PASS local | 5/5 lượt UI trong 2.000 ms, giữ tổng khi reconnect, đúng tổng khi đổi và quay lại video. [Số đo](T06-latency.csv) · [Ca điều hướng và reconnect](T06-navigation.jsonl) |

## T04 — Backend cung cấp địa chỉ RTMP

Mã gốc trả literal sai ở cả `GetStreamKey` và `ResetStreamKey`. Bản sửa đọc `RTMP_SERVER_URL` khi nạp cấu hình và truyền vào một hàm dựng response chung. Studio lấy `server_url` từ API và chờ nhận được giá trị trước khi cho sao chép. Biến build frontend `NEXT_PUBLIC_RTMP_SERVER_URL` đã được gỡ khỏi những điểm sử dụng. [Diff backend](backend.patch) · [Diff frontend](frontend.patch) · [Diff cấu hình](deployment-config.patch)

1. `GET /v1/studio/live/key` và `POST /v1/studio/live/reset-key` đều HTTP 200 và trả `rtmp://127.0.0.1:11935/live`, là địa chỉ cấu hình của test. Khóa thay đổi sau reset. Studio hiển thị đúng địa chỉ và giữ khóa ở trạng thái che.
2. OBS Studio 32.2.0 dùng nguyên server và khóa do API reset trả về. OBS báo đầu ra hoạt động và API buổi phát báo `is_live=true`.
3. Chrome hiển thị 640×360, `currentTime` tiến qua 1,14 s, `readyState=4`, có 2 playlist và 3 segment HTTP 200. Một playlist trả 404 trước khi HLS sẵn sàng. OBS dừng bình thường và API báo offline sau khoảng chờ nối lại.

[Studio với khóa được che](T04-studio.png) · [Khung hình HLS trên Chrome](T04-chrome-hls.png)

## T06 — View Counter khi cập nhật, reconnect và điều hướng

**Tái hiện với bản gốc.** Trì hoãn response metadata của video đã có 6 lượt. WebSocket nhận snapshot 6 trong lúc `videoData` còn rỗng, nhưng giao diện hiển thị 0. Mã cũ bỏ qua frame khi `prev` rỗng. Sau khi bỏ trì hoãn, metadata điền lại 6. Với clip 12 giây, tùy chọn tự phát tiếp mặc định cũng làm Chrome chuyển đường dẫn sang video khác khi clip kết thúc và socket video trước đóng. Ca này xác nhận một nguồn đổi trang có thể ảnh hưởng bộ đo clip ngắn. Trace cũ tại VPS thiếu đường dẫn tại thời điểm socket đóng, nên nguyên nhân cụ thể của lần đóng đó vẫn để mở. [Trace bản gốc](T06-baseline.jsonl)

**Bản sửa.** Tách tổng lượt xem khỏi `videoData`. Metadata, POST ghi nhận và WebSocket cập nhật một bộ đếm có khóa theo ID video. Bộ đếm giữ giá trị lớn nhất đã thấy của video trong tài liệu trình duyệt và bỏ qua snapshot hoặc metadata cũ. Giao diện hiển thị dấu gạch khi video hiện tại chưa có tổng. Callback đã hủy và frame sai ID không cập nhật bộ đếm trang xem. [Diff frontend](frontend.patch)

**Đo năm lượt hợp lệ.** Một Chrome quan sát ở đúng video thử trong cả lượt đo, với tự phát tiếp tắt. Năm tài khoản riêng xem clip HLS thật và dùng vé thật. Bộ đo chỉ cho POST đi tiếp khi Chrome đã phát ít nhất 10 s tính từ khung hình đầu và `currentTime` đã tiến ít nhất 10 s. `BENCHMARK_MODE=false` và các quy tắc đếm trên Redis được giữ. Tab quan sát được chặn cấp vé tại Chrome trong bộ đo. Tất cả năm POST trả HTTP 200 với `recorded=true`, tổng tăng tuần tự 1–5, 0 lượt bị từ chối và 0 lượt thiếu cập nhật UI. API và Redis xác nhận tổng cuối là 5. [Nhật ký T06](T06.jsonl) · [Tổng hợp máy đọc](T06-summary.json) · [API và Redis cuối ca](environment.log)

| Lượt | Tổng | WebSocket từ publish (ms) | DOM từ publish (ms) | Cận trên đến DOM (ms) | Cận trên đến cơ hội vẽ (ms) |
|---|---:|---:|---:|---:|---:|
| 1 | 1 | 193 | 203 | 211 | 379 |
| 2 | 2 | 7 | 20 | 30 | 197 |
| 3 | 3 | 121 | 127 | 133 | 280 |
| 4 | 4 | 117 | 125 | 130 | 222 |
| 5 | 5 | 35 | 47 | 54 | 61 |
| **Min / trung vị / max** | | **7 / 117 / 193** | **20 / 125 / 203** | **30 / 130 / 211** | **61 / 222 / 379** |

Container backend, Node, máy chủ test và Chrome chia sẻ đồng hồ máy thử. Đối chiếu mốc epoch với Chrome trong log. Mốc `frame.ts` là timestamp backend đặt sau khi đã ghi nhận lượt và trước khi publish. Cận trên đo từ lúc bắt đầu gửi POST hợp lệ tới lúc DOM đổi, cộng 2 ms. Cách đo này bao gồm xử lý và đường truyền chiều gửi. Hai lần `requestAnimationFrame` sau DOM dùng làm mốc cơ hội vẽ. Các mốc latency đều đặt sau 10 giây xem tối thiểu.

**Reconnect và đổi video.** Dùng cùng fixture đã có đủ 5 lượt. Buộc socket Chrome đóng một lần và đưa snapshot giả lập cũ bằng 0 ở lần kết nối mới. Sau 1.095 ms, kết nối đã mở lại. Tổng hiển thị vẫn là 5 trong 12 mẫu. Đổi sang video B hiển thị 3. Quay về A, tổng 5 hiển thị trong lúc cả metadata và snapshot đang bị giữ chậm. Sau khi thả response metadata có `views=0`, UI giữ 5. Chrome ghi 0 lỗi JavaScript trong luồng điều hướng. Bộ đo dùng bộ đếm đang hiển thị vì qua điều hướng Chrome có thể còn nhiều node trong DOM. [Trace điều hướng](T06-navigation.jsonl) · [Ảnh sau năm lượt](T06-counter-five.png) · [Ảnh sau reconnect](T06-reconnect.png) · [Ảnh video B](T06-other-video.png)

## Bàn giao trước triển khai

- Cấu hình production cần `RTMP_SERVER_URL=rtmp://pipevid.quanh.top:1935/live` trong env của stack trước khi áp dụng Compose mới. Công cụ `gen-env.sh` chỉ dùng cho env mới. Với stack hiện hữu, thêm riêng biến RTMP để giữ các giá trị xác thực hiện tại.
- Các kết quả T04/T06 áp dụng cho build và fixture cô lập. Lần chạy xác nhận trên VPS cần dùng API của phiên bản mới và đo lại năm lượt trên Chrome trong điều kiện mạng triển khai.
- Phạm vi thay đổi gồm URL RTMP và trạng thái View Counter. File `frontend/tsconfig.tsbuildinfo` đã có thay đổi trước đợt sửa và được loại khỏi diff bàn giao.
