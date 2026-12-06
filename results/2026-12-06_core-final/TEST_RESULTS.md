# Kết quả kiểm thử cuối PipeVid — 06/12/2026

Các giờ trong bảng là UTC+07:00. Phiên bản VPS dùng cho các ca là **backend 0.0.17 · frontend 0.0.20 · worker 0.0.3**. Xem [commit, digest và môi trường](README.md).

| Mã | Ngày giờ (+07:00) | Phiên bản | Kỳ vọng | Kết quả thực tế | Trạng thái | File minh chứng |
|---|---|---|---|---|---|---|
| T01 | 06/12, 12:01–12:03 | Core VPS | Duration/thumbnail tự sinh, phát HLS | 2/2 clip `0:12`, sai lệch 0,000 s. 2/2 JPEG tự sinh hiển thị và video phát được trong Chrome. | PASS | [API](T01-api.jsonl), [job](T01-db.log), [Chrome](T01-browser.jsonl) |
| T02 | 06/12, 12:03–12:05 | Backend `a2a21d385891`, PostgreSQL/MinIO cô lập và truy vấn đọc trên VPS | Backfill kiểm chứng an toàn | 18 ứng viên trên VPS. Trên 5 fixture, sửa ba ca, giữ nguyên một ca đủ dữ liệu, báo lỗi một ca thiếu media. | PASS | [Số lượng VPS](T02-vps-count.log), [fixture](T02-isolated.log) |
| T03 | 06/12, 12:05–12:06 | Core VPS | URL cũ mất truy cập sau xóa thành công | 6/6 URL cũ 200 → 404, chữ ký còn khoảng 6 giờ 54 phút. Studio, API, DB và MinIO khớp. | PASS | [API, PostgreSQL và MinIO](T03-delete.jsonl), [Studio](T03-browser.jsonl) |
| T04 | 06/12, 12:07 | Core VPS | Dùng được RTMP URL hệ thống cấp qua API | API trả `rtmp://live.pipevid.com/live` (DNS `ENOTFOUND`). Studio trả `rtmp://pipevid.quanh.top:1935/live` (TCP kết nối được). | FAIL | [Đối chiếu API/UI](T04-rtmp.jsonl), [ảnh có khóa che](T04-studio-rtmp.png) |
| T05 | 06/12, 12:08–12:20 | Core VPS, OBS 32.2.0, Chrome 158 | Chrome phát liên tục ít nhất 600 giây | Quan sát 602,050 s, phát 601,962 s. Một lần khựng 87,7 ms. Đoạn liên tục dài nhất 381,192 s. | FAIL | [Tổng hợp](T05-summary.json), [Chrome](T05-chrome.jsonl), [sự kiện](T05-events.jsonl), [OBS](T05-obs.jsonl), [encoder](T05-obs-encoder.log), [API](T05-api.jsonl) |
| T06 | 06/12, 12:20–12:23 | Core VPS, Node.js 24.22.1, Chrome 158 | UI cập nhật trong 2.000 ms sau ghi nhận | 5/5 lượt được ghi nhận và đến WebSocket độc lập. 3/5 có mốc UI trong 2.000 ms, hai lượt thiếu cập nhật UI đúng hạn. | FAIL | [Mẫu](T06-views.jsonl), [đồng hồ](T06-clock.jsonl), [CSV](T06-latency.csv) |

## T01 — Duration và thumbnail tự động · PASS

- Tạo hai MP4 tổng hợp H.264/AAC 12 giây, `clip-a` 640×360 (`unlisted`) và `clip-b` 960×540 (`public`, dùng lại cho T06). Bỏ cả thuộc tính `duration` và `thumbnail_url` ở payload cấp URL. Dùng trình tự cũng có trong `tools/scripts/lib.sh` và `upload_timeline.sh`. Nhật ký ghi thêm HTTP status và lọc các trường API trước khi lưu.
- Cả hai clip cấp URL HTTP 201 → PUT HTTP 200 → confirm HTTP 200 với `processing`. Lần đọc đầu tiên thấy `complete` sau 6,153 s và 5,689 s tính từ trước yêu cầu cấp URL. PostgreSQL ghi các thời điểm publish job, bắt đầu và hoàn tất cho cả hai. Bảng `processed_webhooks` ghi `PROCESSING` và `COMPLETED` với kết quả `applied` cho từng clip.
- Worker dùng `ceil(ffprobe format=duration)` và trích JPEG từ nguồn. Nhánh webhook `COMPLETED` điền các trường còn trống rồi API ánh xạ ảnh tự sinh sang đường media ký. API trả `0:12`, bằng 12,000 s từ ffprobe cho từng clip. Hai JPEG trả HTTP 200, MIME `image/jpeg` và giải mã ở 640×360. Studio dùng đúng thumbnail tự sinh và hiển thị cả nhãn `0:12`.
- Chrome ghi `currentTime` tiến tới 2,023 s và 2,013 s, `paused=false`, `readyState=4`, có kích thước hình và không báo lỗi video. Mỗi ca tải master, variant và ba segment HTTP 200.

[Clip A trong Studio](T01-clip-a-studio.png) · [Clip A phát trên Chrome](T01-clip-a-chrome.png) · [JPEG A](T01-clip-a-thumbnail.jpg)

[Clip B trong Studio](T01-clip-b-studio.png) · [Clip B phát trên Chrome](T01-clip-b-chrome.png) · [JPEG B](T01-clip-b-thumbnail.jpg)

## T02 — Backfill metadata video cũ · PASS trong phạm vi fixture

- Công cụ thực tế là `backend/cmd/backfill-video-metadata/main.go` tại commit `a2a21d385891`. Mặc định dry-run. `-apply` ghi dữ liệu, `-video <id>` giới hạn theo video. Bộ lọc chọn video `complete` có `hls_url` và thiếu ít nhất một trường. Duration là tổng `EXTINF` làm tròn lên. Thumbnail lấy từ segment MPEG-TS đầu.
- Trên VPS lúc 12:03:28, truy vấn aggregate trong `BEGIN READ ONLY` đếm 24 video, gồm fixture T01 đã có đủ metadata. Thiếu duration 4, thiếu thumbnail 20, thiếu ít nhất một trường 20, thiếu cả hai 4. Có 18 ứng viên thỏa đủ điều kiện lọc của công cụ. **Số lượng là ảnh chụp tại thời điểm truy vấn. Thao tác backfill chỉ chạy trên fixture cô lập.**
- Dùng 5 dòng tương đương trong PostgreSQL cô lập và HLS tạo từ clip tổng hợp trong MinIO cô lập. Cơ sở dữ liệu fixture chứa các cột mà công cụ sử dụng. Hai JPEG được đọc lại từ MinIO và kiểm tra codec/kích thước bằng ffprobe.
- Ứng dụng cập nhật ba dòng có đủ media. Dòng thiếu cả hai nhận `0:12` và ảnh. Dòng chỉ thiếu ảnh giữ `9:59`. Dòng chỉ thiếu duration nhận `0:12` và giữ đường dẫn ảnh cũ. Dòng có đủ dữ liệu giữ nguyên giá trị và `xmin`. Chạy lại theo ID cho bốn dòng hợp lệ/đầy đủ, mỗi lần chọn 0 dòng và tất cả giá trị, kể cả `xmin`, giữ nguyên.
- **Giới hạn dry-run tái hiện được.** Dòng thứ năm có master và variant hợp lệ nhưng segment đầu vắng mặt. Dry-run báo có thể tạo ảnh vì chỉ đọc playlist. Apply trả lỗi MinIO `The specified key does not exist`, mã thoát 1 và dòng giữ nguyên. Chạy lại cho kết quả tương tự. Có thể bổ sung `StatObject` segment đầu trong dry-run để dự báo chính xác ca này. Khi xét chạy diện rộng, cần kiểm tra tính khả dụng của media ứng viên và có phương án sao lưu/khôi phục.

## T03 — Regression URL media sau xóa · PASS

- Tạo riêng một video thử 12 giây, `unlisted`, chuyển mã hoàn tất. Master thực tế của clip liệt kê **một rendition 480p**. Kiểm tra toàn bộ rendition và cả ba segment của rendition đó. URL được giữ trong bộ nhớ cho lần gọi lại, minh chứng chỉ ghi tên đối tượng, HTTP status và thời gian còn hạn.
- Tài khoản chủ sở hữu gọi DELETE và nhận HTTP 200. API chi tiết với tài khoản chủ trả 404, Studio lọc đúng tiêu đề trả “Không tìm thấy video nào” và số dòng PostgreSQL theo video giảm 1 → 0.
- Cùng các URL có chữ ký của master, variant 480p, segment 000/001/002 và thumbnail đều trả 200 trước xóa và 404 sau xóa. Tại thời điểm kiểm tra lại chữ ký còn 24.835 giây. MinIO HEAD trực tiếp có xác thực cho file gốc, master, variant, ba segment và thumbnail đều chuyển 200 → 404.
- Phạm vi kết luận là ca dọn tệp thành công. Theo `backend/internal/usecase/video/video.go`, nghiệp vụ xóa dòng trước rồi dọn media trong tiến trình xử lý yêu cầu và ghi log khi dọn thất bại. Nếu việc dọn tệp lỗi, URL đã cấp có thể tải đối tượng còn tồn tại đến hết hạn chữ ký.

[Studio trước xóa](T03-studio-before.png) · [Studio sau xóa](T03-studio-after.png)

## T04 — Địa chỉ RTMP trả qua API · FAIL

1. Đăng nhập tài khoản thử, mở Studio → Phát trực tiếp và gọi `GET /v1/studio/live/key`. API trả HTTP 200 và có khóa. Ảnh chỉ chụp trạng thái khóa được che.
2. `server_url` trả `rtmp://live.pipevid.com/live`. Truy vấn DNS trên máy kiểm thử trả `ENOTFOUND`. Studio hiển thị `rtmp://pipevid.quanh.top:1935/live`, phân giải tới VPS 42.96.2.33. Kết nối TCP vào cổng 1935 thành công, khớp cổng SRS Docker công bố. Điều kiện dùng nguyên URL API đã thất bại tại bước phân giải tên, trước khi truyền khóa hay chạy luồng.
3. **Nguyên nhân ở mã backend.** `GetStreamKey` và nhánh đặt lại khóa trong `backend/internal/usecase/livestream/livestream.go` trả literal `rtmp://live.pipevid.com/live`. `frontend/src/features/livestream/components/live-settings.tsx` ưu tiên `config.rtmpServerUrl` được build từ `NEXT_PUBLIC_RTMP_SERVER_URL`, nên UI che khuất lỗi API.
4. Phương án sửa tối thiểu là truyền URL ingest triển khai qua biến cấu hình phía backend và dùng cùng giá trị để tạo response cho cả GET và reset. Sau khi có bản sửa, chạy regression so khớp API/Studio rồi dùng nguyên địa chỉ API trên OBS. T05 chạy riêng qua địa chỉ Studio đã xác minh.

## T05 — OBS → Chrome tối thiểu 600 giây

- OBS 32.2.0 phát clip tổng hợp có đồng hồ nhúng qua RTMP của Studio. Mở Chrome trên trang live của đúng tài khoản thử. Lấy lại cách lấy mẫu của đợt 04/12 và bổ sung `requestVideoFrameCallback` để bắt đầu ở khung hình đầu tiên đang phát, `performance.now()` để tính thời gian, cùng nhật ký sự kiện `waiting`, `playing`, `pause`, `seeking` và lỗi. Đồng hồ trong hình nhận diện tiến độ nguồn, còn thời gian kiểm thử lấy từ Chrome.
- Lần mở OBS đầu tiên bằng lệnh điều khiển cục bộ chỉ tới bước kết nối WebSocket điều khiển, chưa mở RTMP. Lượt đo dưới đây dùng tham số khởi động luồng của OBS cho cùng hồ sơ cục bộ. OBS bắt đầu phát và API báo live lúc 12:09:58. Chrome có khung hình đầu tại 12:10:04,661.
- Có 121 mẫu từ Chrome, khoảng cách lớn nhất giữa hai mẫu là 5,119 s. Quan sát 602,050 s, thời gian phát theo đồng hồ sau khi trừ khoảng chờ 601,962 s, `currentTime` tiến 601,945 s. Có một lần `waiting` sau 220,771 s, kéo dài 87,7 ms rồi trở lại `playing`. Đoạn liên tục dài nhất 381,192 s. Tất cả mẫu định kỳ có hình 640×360 và `readyState=4`, trong khi sự kiện `waiting` ghi `readyState=2`.
- Chrome tải 145 playlist và 145 segment HTTP 200. Có một playlist HTTP 404 trước khung hình đầu tiên. Trong cửa sổ tính điểm, bộ đo không ghi nhận lỗi HTTP hoặc lỗi tải playlist/segment. Cuối cửa sổ, Chrome đang phát và không có lỗi media. OBS ghi 608,266 s, 0 frame bị bỏ trong bộ đếm đầu ra và trạng thái kết nối ổn định ở mẫu cuối.
- OBS chấp nhận dừng bình thường lúc 12:20:07. API vẫn trả `live=true` ngay trước khi hết khoảng chờ nối lại. API ghi `ended_at` lúc 12:20:37,710, và lần kiểm tiếp xác nhận `live=false`.
- **Kết luận FAIL theo tiêu chí 600 s liên tục.** Tổng thời gian phát vượt 600 s nhưng có gián đoạn được ghi nhận. Chrome tại thời điểm `waiting` chỉ báo đủ dữ liệu cho vị trí hiện tại. Nhật ký xác nhận đã phục hồi, chưa xác định nguyên nhân làm thiếu dữ liệu phát tiếp. Nếu cần định vị, ghi thêm buffer ahead và TTFB từng segment quanh sự kiện. Dùng thiết lập OBS tương đương với khoảng keyframe 2 s để đối chiếu GOP hiện tại 250 frame ở 30 fps trong cùng điều kiện.

[Ảnh nguồn OBS](T05-obs-source.png) · [Chrome lúc bắt đầu](T05-chrome-start.png) · [Chrome sau mốc 600 s](T05-chrome-end.png) · [Nhật ký yêu cầu media](T05-network.jsonl)

## T06 — Độ trễ View Counter đến Chrome

- Dùng video thử công khai `clip-b`, một Chrome quan sát và năm tài khoản đăng nhập riêng để backend chống trùng theo user ID. Tận dụng cơ chế mở WebSocket, parse `total_views` và mốc `ts` trong `tools/scripts/ws_view_latency.mjs`. Dùng tab phát video thật để nhận vé và thực hiện POST từ giao diện. Bộ đo giữ POST ở phía client cho đến khi đủ 10 giây từ khung hình đầu và media đã tiến ít nhất 10 giây. Tab quan sát mở WebSocket và bị chặn cấp vé tại máy kiểm thử để tránh tự tăng lượt.
- Cả năm vé trả HTTP 200 với `min_watch_seconds=10`. Các POST trả HTTP 200, `recorded=true`, tổng nối tiếp 1–5 và 0 lượt bị từ chối. Thời gian xem từ khung hình đầu đến lúc gửi POST trên máy thử là 10.061–10.130 ms. `GET /v1/videos/:id` sau lượt chính trả 5, khớp số cập nhật cuối hiển thị lúc chụp.
- **Mốc đo.** Backend tăng bộ đếm Redis rồi đọc tổng và đặt `frame.ts` trước khi publish NATS. Vì vậy chênh lệch từ `frame.ts` là ước lượng tính từ lúc publish. Thời gian từ lúc client gửi chính POST được chấp nhận đến lúc DOM đổi, cộng biên 2 ms, là cận trên của độ trễ sau ghi nhận. Cận này bao gồm mạng chiều gửi và xử lý trước khi tăng bộ đếm. Cả hai cách đều bắt đầu sau thời gian xem tối thiểu. Mốc hiển thị bổ sung là lần `requestAnimationFrame` thứ hai sau DOM đổi, dùng làm cận thực nghiệm cho cơ hội vẽ khung hình.
- **Đồng hồ.** So sánh tám mẫu SSH trên kết nối đã mở ở mỗi đầu lượt đo. RTT ngắn nhất trước/sau là 29/28 ms. Khoảng lệch VPS trừ máy thử là [−31, +1] ms, lấy trung điểm −15 ms (biên ±16 ms) khi tính từ `frame.ts`. Chrome và Node trên cùng máy được đối chiếu bằng `Date.now()` và `performance.timeOrigin + performance.now()` trước/sau. VPS đang dùng Redis, benchmark mode tắt và worker có chu kỳ đồng bộ PostgreSQL 2 phút. Đo tại trình duyệt theo cập nhật WebSocket và API cộng số đang chờ ghi lô. [Đồng hồ](T06-clock.jsonl) · [Runtime](T06-runtime.log)

| Lượt | Tổng | Node WS từ publish (ms) | Chrome WS đúng frame (ms) | DOM từ publish (ms) | Cận trên đến DOM (ms) | Cận trên đến cơ hội vẽ (ms) |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 73 | — | — | — | — |
| 2 | 2 | 112 | 112 | 117 | 142 | 306 |
| 3 | 3 | 60 | 60 | 63 | 85 | 289 |
| 4 | 4 | 202 | — | 1.832 | 1.851 | 1.923 |
| 5 | 5 | 43 | — | — | — | — |
| **Min / trung vị / max** | | **43 / 73 / 202** | **60 / 86 / 112** | **63 / 117 / 1.832** | **85 / 142 / 1.851** | **289 / 306 / 1.923** |

Lượt 4 quan sát được tổng đúng trong DOM nhưng thiếu cặp frame Chrome có cùng `ts` với frame Node. Hai lượt 1 và 5 thiếu mốc DOM trong cửa sổ đợi hơn 5 giây cho từng lượt. Ảnh cuối cho thấy UI đã về tổng 5 sau cửa sổ đợi của lượt 5. Tệp CSV giữ cả năm lượt, kể cả dòng thiếu mẫu. Quy trình ghép đầy đủ của runner chỉ khớp 2/5 vì yêu cầu cả frame đúng timestamp lẫn DOM. **Kết luận FAIL ở lượt chính** với 3/5 lượt có bằng chứng hiển thị trong ngưỡng 2.000 ms. WebSocket độc lập nhận đủ 5/5 lượt.

[CSV lượt chính](T06-latency.csv) · [Ảnh UI trước](T06-counter-before.png) · [Ảnh UI sau](T06-counter-after.png)

**Đo chẩn đoán bổ sung.** Hai lượt độc lập tiếp theo giữ cùng phiên bản và video, nâng tổng từ 5 lên 7. Cả hai được ghi nhận, nhận được frame Chrome đúng `ts` và hiện trên DOM. Node WS từ publish lần lượt 209,5 và 214,5 ms. Cận trên đến DOM là 236 và 242 ms, đến cơ hội vẽ là 433 và 382 ms. Giữa hai lượt, trace Chrome ghi socket đóng với `code=1005`, `wasClean=true` và bộ đếm lượt xem tạm trở về **0** dù tổng đúng đang là **6**. Sau khoảng 7,03 giây, DOM trở lại **6** khi có snapshot từ kết nối mở lại. Đo bổ sung giữ riêng để bảo toàn kết quả lượt chính. API cuối đếm 7. [Trace vòng đời WebSocket](T06-diag-sockets.jsonl) · [CSV chẩn đoán](T06-diag-latency.csv) · [Nhật ký chẩn đoán](T06-diag-views.jsonl)

**Phân tích.** Backend ghi nhận đủ lượt và phát frame tới socket độc lập trong các mẫu chính. Dấu vết Chrome cho thấy gián đoạn kết nối cùng việc hiển thị lại giá trị mặc định của trang xem. `watch-view.tsx` dựng tổng mặc định từ state trang xem, còn `view-socket.ts` đóng socket khi hủy đăng ký và nhận snapshot khi kết nối lại. Chưa xác định tác nhân khởi phát việc đóng socket hoặc đặt lại state. Khoanh vùng bằng log vòng đời của `WatchView`, đường dẫn và sự kiện kết nối. Sau khi xác định nguyên nhân, giữ tổng gần nhất khi đăng ký lại trên cùng video và xác minh nhận snapshot/cập nhật trong 2 giây. Sau đo, video thử được chuyển sang `unlisted`. [Trạng thái fixture](T06-cleanup.jsonl)

## Nội dung để cập nhật báo cáo tốt nghiệp

- **Mục 3.8 và Phụ lục.** Ghi phiên bản VPS 0.0.17 / 0.0.20 / 0.0.3. Bổ sung 2/2 video tự sinh metadata và phát HLS. Với backfill, ghi rõ 18 ứng viên tại thời điểm đếm và kết quả trên 5 fixture cô lập. Với xóa, ghi phạm vi 1 rendition và 3 segment, các URL cũ còn hạn trả 404 sau khi dọn tệp thành công.
- **Các mục 3.6.4, 3.6.6 và Kết luận.** Ghi rõ lỗi URL RTMP trong API, đường Studio đã dùng cho phép đo OBS, tổng 601,962 giây phát có một gián đoạn, và View Counter chỉ có 3/5 mốc UI trong ngưỡng ở lượt chính. Có thể trích bảng độ trễ WebSocket riêng với số liệu DOM riêng.
- **Các việc còn vướng.** Cấp RTMP từ cấu hình triển khai ở backend, làm rõ gián đoạn HLS ở thời điểm Chrome thiếu dữ liệu phát tiếp và chẩn đoán bộ đếm trên Chrome khi socket hoặc state trang xem được tạo lại. Với dữ liệu cũ, dry-run dự báo được ứng viên theo trường dữ liệu nhưng cần kiểm tra segment tồn tại trước khi lên lịch chạy có sao lưu.

## Phạm vi đợt kiểm

Lượt này gồm đợt kiểm T01–T06 trên tài khoản và media tổng hợp được tạo cho kiểm thử, truy vấn chỉ đọc trên VPS và ghi thử backfill cục bộ trên dữ liệu cô lập. Số liệu ABR và OBS nối lại tiếp tục dẫn [lượt 04/12](../2026-12-04_core/). B2 dẫn [lượt đo bằng máy riêng 29/11](../2026-11-29_b2_remote/): ở mức đặt 1.000 req/s, Redis thực tế đạt 974,4–998,9 req/s, p95 94,6–300,4 ms, sai số 0 trong phạm vi đo. Tài liệu này là đầu vào để đối chiếu các mục liên quan trong Google Docs.
