# Kiểm thử core trên VPS ngày 04/12/2026

Kết quả đối chiếu Mục 3.8 của bản Word nộp. Lượt này dùng backend 0.0.16, frontend 0.0.19 và worker chuyển mã 0.0.2. Hai clip VOD tổng hợp dài 12 giây. Các bản ghi dưới đây trích từ lượt thử gốc, với định danh clip đã ẩn.

| Hạng mục | Kết quả | Minh chứng |
| --- | --- | --- |
| Tải lên và phát VOD | Hai clip qua đủ bước cấp URL, PUT và xác nhận, lần đầu thấy hoàn tất sau 5,44 và 5,79 giây. API có HLS. Thời lượng và ảnh đại diện còn trống khi đầu vào bỏ trống. | [Nhật ký VOD](vod.log) |
| Giao diện và API | Có kết quả TC-03, 04, 05, 24, 25. Trang xem vừa khung ở 390, 756 và 1.365 px. | [Kiểm thử giao diện](kiem-thu-giao-dien.log) · [Đối chiếu API](doi-chieu-api.log) |
| TC-25 | DELETE trả HTTP 200. Studio, PostgreSQL và MinIO được đối chiếu. Lượt này chưa gọi lại các liên kết playlist chất lượng và segment đã cấp. | [Nhật ký xóa video](tc-25-xoa-video.log) |
| ABR ở 1,5 Mbit/s | Cả 3 lượt bắt đầu tải mức 480p trong 12 giây. Có 2/3 lượt tải xong trong 12 giây và 2/3 lượt đạt tổng khựng tối đa 2 giây. | [Số đo ba lượt ABR](abr-1500kbps.csv) |
| OBS và phát trên Chrome | Bốn mốc đo trên Chrome cho độ trễ khoảng 16,3–17,6 giây. Lượt dài ghi nhận 557,5 giây phát trước khi ngắt nguồn. Lượt thử nối lại ngắn ghi nhận phát tiếp sau khi OBS kết nối lại. | [Lượt OBS đầu](obs-lan-dau.log) · [Nguồn OBS lượt dài](obs-nguon-luot-dai.log) · [Chrome lượt dài](obs-chrome-luot-dai.csv) · [Nguồn OBS khi nối lại](obs-nguon-noi-lai.log) · [Chrome khi nối lại](obs-chrome-noi-lai.csv) · [Bốn mốc đo trên Chrome](obs-do-tre-chrome.json) · [Hình 3.39](Hinh_3.39_obs-dong-ho.png) · [Hình 3.40](Hinh_3.40_obs-chrome.png) |
| Môi trường | Cấu hình VPS, phiên bản triển khai và kiểm tra trạng thái backend. | [Thông tin VPS](moi-truong-vps.log) |

Các cột `downRequestMs` và `downFinishMs` trong dữ liệu ABR tính từ lúc hạ băng thông. Cột `upRequestMs` tính từ lúc khôi phục băng thông. Ô trống ở lượt 3 nghĩa là chưa quan sát yêu cầu tải lại 720p trong 27 giây sau khi khôi phục.
