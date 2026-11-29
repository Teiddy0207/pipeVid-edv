# Cấu hình máy đo — VPS (AZVPS, gói Cheap 5)

Dùng cho các bảng B1–B4 chính thức (tuần 12–14). Số đo trên laptop (xem [MACHINE.md](MACHINE.md)) chỉ là bản sơ bộ.

| Thành phần | Giá trị |
|---|---|
| Nhà cung cấp / gói | AZVPS — Cheap 5 |
| CPU | 3 vCPU, Intel Xeon Platinum 8171M @ 2,6 GHz (máy ảo KVM, chia sẻ) |
| RAM | 5,8 GiB |
| Đĩa | 40 GB (vda1) |
| Hệ điều hành | Ubuntu 24.04 LTS |
| Docker / Compose | 29.1.3 / 2.40.3 |
| Go | 1.26.0 (bản chính thức từ go.dev, đã kiểm SHA-256) |
| FFmpeg | 6.1.1 (apt) — **khác laptop (8.0.1)**; cùng tham số `libx264 veryfast` |
| k6 | v0.56.0 (cùng binary với laptop) |
| Hạ tầng (Docker) | postgres 18.4-alpine, nats 2.14-alpine (JetStream), redis 7-alpine, minio RELEASE.2025-01-20T14-49-07Z |
| Backend / worker | chạy trực tiếp trên máy (không trong container), `PG_POOL_MAX=10` |
| Mạng | mọi cổng dịch vụ chỉ nghe 127.0.0.1; tường lửa `ufw` chỉ cho SSH (22) |

Đo trên máy này là đo **tại chỗ** (bộ tạo tải chạy cùng máy), nên không có độ trễ mạng; bộ tạo tải tranh CPU với hệ thống — ghi rõ trong báo cáo.

Số đo đầu tiên trên VPS: `e2e_transcode.sh` 29/29 PASS; clip 120 s → T2 = 70,1 s (0,58× độ dài clip; laptop: 37,1 s).
