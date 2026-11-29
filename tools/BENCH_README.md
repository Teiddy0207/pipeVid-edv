# PipeVid bench, E2E & Benchmark Dashboard

Scripts that check the system end to end and measure it for the evaluation
chapter of the proposal. Contract they test: [docs/message-contract.md](../docs/message-contract.md).

Requirements: `docker`, `go`, `curl`, `jq`, `openssl`, `ffmpeg`/`ffprobe`.

---

## Chạy bộ đo chương đánh giá (một lệnh cho mỗi bảng)

Máy đo: ghi cấu hình thật vào `bench/results/MACHINE.md` (CPU, RAM, không GPU). Video test:
`bench/media/test_1080p_30s.mp4` (30 s) và `test_1080p_120s.mp4` (120 s, giới hạn trên của đề cương) —
1080p/30 fps/~5 Mbps + AAC, sinh bằng `ffmpeg testsrc2` (nội dung tổng hợp, ghi rõ trong báo cáo).
Hạ tầng: `cd backend && docker compose up -d db nats redis minio`.

| Bảng | Lệnh | Kết quả |
|---|---|---|
| **B1** p95 API upload + T2, queue vs đồng bộ, 1/5/10/20/30/50 job (clip 30 s) và 1/5 job (clip 120 s) | `bench/scripts/run_b1.sh` (~50 phút) | `results/b1_queue.jsonl`, `b1_sync.jsonl` |
| **B2** view counter 100/500/1000 req/s, Redis batch vs ghi thẳng DB, có kiểm mất đếm | `bench/scripts/run_b2.sh` (~15 phút) | `results/b2_redis.jsonl`, `b2_direct_db.jsonl`, `b2_k6_*.json` |
| **B3** độ trễ HLS (T2 tách giai đoạn + tải playlist/segment) | trong `run_b1.sh` và `run_b4.sh` | `b1_queue.jsonl`, `b3_hls.jsonl` |
| **B4** CPU/RAM theo số worker (1/2/3, cùng lô 20 job) | `bench/scripts/run_b4.sh` (~15 phút) | `results/b4_workers.jsonl` |
| Idempotency | `bench/scripts/e2e_transcode.sh`, `bench/scripts/idempotency_redelivery.sh` | `results/e2e_transcode.log`, `idempotency_redelivery.log` |
| Điểm hỏng NATS | `bench/scripts/nats_outage.sh` | `results/nats_outage.log` |

Gộp thành bảng markdown: `python3 bench/scripts/make_tables.py > bench/results/tables.md`.

Quy ước đo (áp dụng cho mọi biến thể, không đổi giữa các lần chạy):

* `backend_local.sh` dựng backend với `BENCHMARK_MODE=true` (bỏ vé 10 s và trần view/IP — nếu không mọi request từ một máy bị chặn), `RATE_LIMIT_ENABLED=false`, `PG_POOL_MAX=10`. Chỉ biến đang kiểm tra thay đổi: `--sync` (FFmpeg chạy **trong request**, chặn tới khi xong) hoặc `--view-direct-db` (`UPDATE videos SET views = views+1` mỗi view).
* Tất cả N job được xác nhận **cùng một lúc** (hàng rào), đo `confirm-upload` phía client; T2 lấy từ mốc thời gian trong DB (`queued_at → transcode_completed_at`).
* p95 = nearest-rank. Ngưỡng p95 ≤ 500 ms (20 job) và 1.000 req/s là **mục tiêu**: không đạt thì báo số thật.
* Mỗi request view là một người xem khác nhau (User-Agent riêng) với vé thật → 1 request = 1 view, nên "mất đếm" = số đã ghi nhận − số hệ thống đếm.
* CPU là toàn máy (ffmpeg sinh/tắt liên tục); đo thêm CPU nền (`idle_cpu_pct`) trước mỗi lần chạy để biết nhiễu.

Công cụ: `bench/cmd/pipebench` (Go, chỉ stdlib: `transcode`, `tickets`, `hls`, `sample`) và k6 (`bench/k6/views.js`,
`bench/k6/transcode.js`, binary `bench/k6/k6`). Dashboard trực quan cũ `bench/cmd/benchdash` chỉ để minh hoạ khi bảo vệ;
số liệu trong báo cáo lấy từ các script trên.

---

## 1. Start the stack (host processes + compose infra)

```bash
cd backend
docker compose up -d db nats redis minio
go run -tags migrate ./cmd/app            # backend on :8080, applies migrations
```

In another terminal, one transcode worker (settings read from `backend/.env`):

```bash
bench/scripts/worker_local.sh
```

## 2. Pipeline + idempotency E2E (scenarios 2 and 3, §7.5)

```bash
bench/scripts/e2e_transcode.sh                     # generated 20 s 1080p clip
VIDEO=/path/to/clip_1080p.mp4 bench/scripts/e2e_transcode.sh
```

Checks: upload → transcode → public HLS with exactly 720p + 480p, the
PROCESSING/COMPLETED keys recorded once, `queued_at ≤ transcode_started_at ≤
transcode_completed_at`, a redelivered COMPLETED is a duplicate no-op, 10
concurrent identical webhooks → exactly 1 applied, FAILED after COMPLETED →
`invalid_transition`, an event of another job → `stale_job`, a key that does
not match the body → 400. It also prints the upload→playable latency (T2).

## 3. Worker dies before acking (scenario 1, §7.5)

Stop the worker from step 1 first — this script runs its own:

```bash
bench/scripts/idempotency_redelivery.sh            # AckWait shortened to 20 s
```

A worker started with `FAULT_EXIT_BEFORE_ACK=true` exits right after the
COMPLETED webhook; a fresh worker gets the job redelivered by NATS (attempt 2),
redoes it, and its webhooks come back as duplicates: still 2 keys, same status
and HLS URL, one video row.

Note: the worker applies its `ACK_WAIT` to the shared consumer at start-up, so
start the regular worker again afterwards to restore the 60 s default.

## 4. Live view counter latency (criterion V3)

```bash
node bench/scripts/ws_view_latency.mjs <public_video_id> [views=5]
DEBUG=1 node bench/scripts/ws_view_latency.mjs <public_video_id>   # print every frame
```

Opens the watch page's WebSocket, records the views as distinct anonymous
viewers and prints `latency = frame arrival − frame.ts` (server time of the
INCR, same machine clock). Exits 1 above 2 s. Anonymous views are capped at 10
per IP per hour per video, so a run from localhost can count at most 10 views
per video per hour (the load tests lift this with `BENCHMARK_MODE`).

## 5. k6 scripts (yêu cầu cài k6)

```bash
# Transcode load test — 5 job đồng thời
k6 run --vus 5 --iterations 5 -e BASE_URL=http://localhost:8080 -e JWT_TOKEN=<token> bench/k6/transcode.js

# View counter load test — 1000 rps trong 30 giây
k6 run --vus 100 --duration 30s -e BASE_URL=http://localhost:8080 -e VIDEO_ID=<id> bench/k6/views.js
```

## Unit / integration tests

```bash
docker run --rm -d --name pipevid-test-pg -e POSTGRES_USER=test -e POSTGRES_PASSWORD=test -e POSTGRES_DB=test -p 55432:5432 postgres:18.4-alpine
docker run --rm -d --name pipevid-test-nats -p 54222:4222 nats:2.14-alpine -js

cd backend && TEST_PG_URL='postgres://test:test@localhost:55432/test?sslmode=disable' TEST_NATS_URL=nats://localhost:54222 \
  go test $(go list ./... | grep -v integration-test)
cd transcode && TEST_NATS_URL=nats://localhost:54222 go test -race ./internal/...
```

Tests needing Postgres/NATS are skipped when the variables are unset. Point
them only at these throwaway containers: they create and delete databases and
streams.

## 5. Live chat & hearts through the Redis Stream

```bash
# backend with RATE_LIMIT_ENABLED=false, SRS up, ≥ 1 live-agg worker running
node bench/scripts/live_events_check.mjs [chats=300] [hearts=2000] [users=5]
CONCURRENCY=50 node bench/scripts/live_events_check.mjs 1000 10000 10
```

Publishes a real RTMP stream with ffmpeg (`testsrc`) so SRS opens a real
session, sends the chats/hearts in parallel, then polls the session totals
(`GET /v1/live/streams/:id/sessions`) until they equal what the API accepted.
Prints the per-metric error, the time to converge after the last request and
API p50/p95. Exits 1 on any mismatch or no convergence within 60 s.

Crash between COMMIT and XACK: stop the workers, start one with
`LIVE_AGG_FAULT_EXIT_BEFORE_ACK=true` (it exits after its first committed
batch), run the script, then start a normal worker — totals must still match
and its log shows `reclaimed pending entries` + `skipped already-applied entries`.
