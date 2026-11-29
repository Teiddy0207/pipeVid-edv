#!/usr/bin/env bash
# The view-counter worker (view-sync/): flushes Redis counters into videos.views
# every VIEW_SYNC_INTERVAL (default 2m, as in BUSINESS_REQUIREMENTS §3.1).
#
# Usage:  bench/scripts/viewsync_local.sh start     # runs in the background
#         bench/scripts/viewsync_local.sh stop
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="${TMPDIR:-/tmp}"
BIN="$TMP/pipevid-view-sync"
ENV_FILE="${ENV_FILE:-$ROOT/backend/.env}"
env_get() { grep -E "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2-; }

stop() {
	pkill -f "^$BIN" 2>/dev/null || true
	sleep 0.5
}

case "${1:-}" in
start)
	stop
	(cd "$ROOT/view-sync" && go build -o "$BIN" .)
	PG_URL="${PG_URL:-$(env_get PG_URL)}" REDIS_ADDR="${REDIS_ADDR:-$(env_get REDIS_URL)}" \
		VIEW_SYNC_INTERVAL="${VIEW_SYNC_INTERVAL:-2m}" \
		nohup "$BIN" >"$TMP/pipevid-view-sync.log" 2>&1 &
	sleep 2
	pgrep -f "^$BIN" >/dev/null && echo "view-sync worker up (every ${VIEW_SYNC_INTERVAL:-2m})" || { echo "view-sync failed, see $TMP/pipevid-view-sync.log" >&2; exit 1; }
	;;
stop) stop ;;
*) echo "usage: $0 start | stop" >&2; exit 2 ;;
esac
