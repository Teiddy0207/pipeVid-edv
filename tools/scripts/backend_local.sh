#!/usr/bin/env bash
# Start / stop the backend on the host in the configuration the experiments
# need. Every variant uses the same pool and limits, so only the variable under
# test changes between runs.
#
# Usage:  bench/scripts/backend_local.sh start [--sync] [--view-direct-db]
#         bench/scripts/backend_local.sh stop
#
# Fixed for all runs:  BENCHMARK_MODE=true (no 10 s ticket wait, no per-IP view
# cap), RATE_LIMIT_ENABLED=false, PG_POOL_MAX=10, LOG_LEVEL=warn.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="${BACKEND_BIN:-${TMPDIR:-/tmp}/pipevid-backend}"
PIDFILE="${TMPDIR:-/tmp}/pipevid-backend.pid"
LOG="${BACKEND_LOG:-${TMPDIR:-/tmp}/pipevid-backend.log}"

stop() {
	if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
		kill "$(cat "$PIDFILE")"
		for _ in $(seq 1 30); do kill -0 "$(cat "$PIDFILE")" 2>/dev/null || break; sleep 0.5; done
	fi
	rm -f "$PIDFILE"
	# a backend started by hand (go run) on :8080
	local p
	p=$(ss -ltnp 2>/dev/null | awk '/:8080 /{print $NF}' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2 || true)
	[[ -n "$p" ]] && kill "$p" 2>/dev/null || true
	sleep 1
}

start() {
	local mode=async view=redis
	for a in "$@"; do
		case "$a" in
		--sync) mode=sync ;;
		--view-direct-db) view=direct_db ;;
		esac
	done
	stop
	(cd "$ROOT/backend" && go build -tags migrate -o "$BIN" ./cmd/app)
	(
		cd "$ROOT/backend"
		BENCHMARK_MODE=true RATE_LIMIT_ENABLED=false PG_POOL_MAX="${PG_POOL_MAX:-10}" LOG_LEVEL=warn \
			TRANSCODE_MODE="$mode" VIEW_COUNTER_MODE="$view" \
			FFMPEG_PATH="${FFMPEG_PATH:-ffmpeg}" FFPROBE_PATH="${FFPROBE_PATH:-ffprobe}" \
			TEMP_DIR="${TMPDIR:-/tmp}/pipevid-sync" \
			nohup "$BIN" >"$LOG" 2>&1 &
		echo $! >"$PIDFILE"
	)
	for _ in $(seq 1 60); do
		[[ "$(curl -s -o /dev/null -w '%{http_code}' localhost:8080/healthz)" == 200 ]] && {
			echo "backend up: TRANSCODE_MODE=$mode VIEW_COUNTER_MODE=$view (log: $LOG)"
			return
		}
		sleep 1
	done
	echo "backend did not come up, see $LOG" >&2
	exit 1
}

case "${1:-}" in
start) shift; start "$@" ;;
stop) stop ;;
*) echo "usage: $0 start [--sync] [--view-direct-db] | stop" >&2; exit 2 ;;
esac
