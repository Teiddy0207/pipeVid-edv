#!/usr/bin/env bash
# Run the transcode worker (transcode/cmd/worker) on the host against the
# compose infrastructure, reading NATS/MinIO/secret settings from backend/.env.
#
# Usage:  bench/scripts/worker_local.sh                 (normal worker)
#         FAULT_EXIT_BEFORE_ACK=true bench/scripts/worker_local.sh
#
# Any variable already set in the environment wins over backend/.env, so e.g.
# ACK_WAIT=30s or RENDITIONS=1080p,720p can be passed on the command line.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT/backend/.env}"
BIN="${WORKER_BIN:-${TMPDIR:-/tmp}/pipevid-transcode-worker}"

env_get() { grep -E "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2-; }

export NATS_URL="${NATS_URL:-$(env_get NATS_URL)}"
export MINIO_ENDPOINT="${MINIO_ENDPOINT:-$(env_get MINIO_ENDPOINT)}"
export MINIO_ACCESS_KEY="${MINIO_ACCESS_KEY:-$(env_get MINIO_ACCESS_KEY)}"
export MINIO_SECRET_KEY="${MINIO_SECRET_KEY:-$(env_get MINIO_SECRET_KEY)}"
export INTERNAL_WEBHOOK_SECRET="${INTERNAL_WEBHOOK_SECRET:-$(env_get INTERNAL_WEBHOOK_SECRET)}"
export BACKEND_WEBHOOK_URL="${BACKEND_WEBHOOK_URL:-http://localhost:8080/internal/webhooks/transcode}"
export BACKEND_BASE_URL="${BACKEND_BASE_URL:-http://localhost:8080}"
export TEMP_DIR="${TEMP_DIR:-${TMPDIR:-/tmp}/pipevid-transcode}"

if [[ "${SKIP_BUILD:-}" != "true" ]]; then
	(cd "$ROOT/transcode" && go build -o "$BIN" ./cmd/worker)
fi
exec "$BIN"
