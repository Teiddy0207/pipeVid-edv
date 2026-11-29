# PipeVid — Hướng dẫn dựng và chạy lại

Tài liệu cho người chấm hoặc người muốn tái lập kết quả của đồ án.
- Phiên bản đã triển khai và đo: xem PHỤ LỤC của quyển (repo/tag từng thành phần).
- Tài liệu triển khai lên VPS chi tiết: `docs/DEPLOY_PROD_VPS.md`.
- Bộ đo và kiểm thử: `bench/README.md`.

## 1. Thành phần

| Thư mục | Vai trò | Ngôn ngữ |
|---|---|---|
| `backend/` | Backend API (modular monolith): tài khoản, video, livestream, tương tác, webhook, vé xem | Go (Fiber) |
| `transcode/` | Transcode worker: nhận job từ NATS JetStream, chạy FFmpeg ra HLS 720p/480p, báo kết quả bằng webhook | Go + FFmpeg |
| `view-sync/` | Đồng bộ lượt xem từ Redis xuống PostgreSQL theo lô | Go |
| `live-agg/` | Tổng hợp chat và lượt tim livestream từ Redis Stream | Go |
| `frontend/` | Giao diện web: người xem, Studio, phòng livestream | Next.js / TypeScript |
| `bench/` | Script kiểm thử đầu-cuối, gây lỗi chủ động, đo tải B1/B2 | Bash, Go, k6, Node |

Hạ tầng: PostgreSQL 18, NATS 2.x (JetStream), Redis 7, MinIO, SRS 5. Tất cả chạy bằng Docker.

## 2. Yêu cầu máy

- Docker và Docker Compose v2
- Go ≥ 1.26 (chỉ cần khi chạy backend/worker ngoài container)
- Node.js ≥ 20 và npm (frontend)
- Để chạy bộ đo: `curl`, `jq`, `openssl`, `ffmpeg`/`ffprobe`, k6 (có sẵn binary trong `bench/k6/`)

## 3. Chạy toàn bộ ở máy cá nhân

### 3.1. Cấu hình

```bash
cp backend/.env.example  backend/.env     # điền mật khẩu DB, JWT secret, INTERNAL_WEBHOOK_SECRET
cp frontend/.env.example frontend/.env    # mặc định trỏ về localhost, thường không cần sửa
```

`INTERNAL_WEBHOOK_SECRET` phải giống nhau giữa backend, transcode worker và SRS. Docker Compose đã truyền cùng một biến cho cả ba.

### 3.2. Hạ tầng + backend + worker (Docker Compose)

```bash
cd backend
docker compose up -d --build db nats redis minio srs app transcode-worker view-sync live-agg
bash ../bench/scripts/minio_buckets.sh   # tạo bucket raw-videos, hls-streams lần đầu
```

Các cổng mở ra máy: API `8080`, PostgreSQL `5435` (đổi bằng `POSTGRES_PORT_EXTERNAL` nếu trùng), MinIO `9000` (console `9001`), SRS RTMP `1935`, SRS HTTP `8082`.

**Cách khác** (khi sửa code backend): chỉ chạy hạ tầng bằng Compose, còn backend chạy tay:

```bash
cd backend
docker compose up -d db nats redis minio srs
go run -tags migrate ./cmd/app      # -tags migrate: tự áp dụng migration lúc khởi động
```

Nếu thiếu `-tags migrate`, migration không chạy và một số API sẽ lỗi do thiếu cột.

### 3.3. Frontend

```bash
cd frontend
npm install
npm run dev          # http://localhost:3000
```

### 3.4. Kiểm tra nhanh

```bash
curl -s http://localhost:8080/healthz          # backend sống
bash bench/scripts/e2e_transcode.sh            # upload → chuyển mã → phát được, webhook trùng: 29 PASS
```

Phát trực tiếp: trong OBS chọn Custom server `rtmp://localhost:1935/live`. Stream key lấy ở Studio → Phát trực tiếp.

## 4. Tái lập kết quả trong quyển

| Kết quả | Lệnh | Bằng chứng đã lưu |
|---|---|---|
| Bảng 3.14 — chấp nhận API, quyền truy cập | `API=https://<tên miền> MINIO=https://<tên miền media> bash bench/scripts/api_acceptance.sh` | `bench/results/2026-11-23_vps2/A2_api_acceptance_after_fix.log` |
| Bảng 3.10, 3.15 — webhook trùng, worker chết trước ACK | `bench/scripts/e2e_transcode.sh`, `idempotency_redelivery_docker.sh` | `…/F1b_*.log`, `F2_*.log` |
| Bảng 3.15 — NATS sập, khe DB/NATS, view-sync chết | `nats_outage.sh`, `enqueue_gap_docker.sh`, `viewsync_crash_docker.sh` | `…/F3*.log`, `F4_*.log`, `F5F6_*.log` |
| Bảng 3.5–3.9 — B1 hàng đợi/đồng bộ, B2 lượt xem | `bench/scripts/run_b1b2_docker.sh` (xem `bench/KE_HOACH_DO_B1_B2.md`) | `…/bench-20261123/`, `…/bench-rerun-20261125/` |
| Timeline từng mốc của một upload | `bench/scripts/upload_timeline.sh <clip> 3 <thư mục>` | `bench/results/2026-11-25_timeline/` |
| ABR (chế độ Tự động) | `node bench/scripts/abr_check.js <video-id> <thư mục>` (cần playwright-core và Chrome) | `bench/results/2026-11-25_abr/` |
| Truy vết FR/NFR → ca thử → chứng cứ | — | `bench/results/TRUY_VET_FR_NFR_TC.md` |

Lưu ý khi tái lập:
- Bộ đo chạy backend ở chế độ đo (`BENCHMARK_MODE=true`, tắt rate limit). **Không** dùng chế độ này cho môi trường có người dùng thật.
- Các script tạo tài khoản `*@bench.test`. Xóa sạch tài khoản và dữ liệu của chúng bằng `bench/scripts/cleanup_bench_data.sh`; script tự sao lưu DB trước khi xóa.
- Số đo phụ thuộc cấu hình máy. Máy dùng trong quyển được mô tả ở `bench/results/2026-11-23_vps2/00_machine.md` (3 vCPU, 5,8 GB RAM).

## 5. Triển khai lên VPS

Xem `docs/DEPLOY_PROD_VPS.md`: build và push image, nginx + HTTPS, secret, bucket MinIO, kiểm tra. File compose dùng trên server là `docker-compose-prod.yml`.
