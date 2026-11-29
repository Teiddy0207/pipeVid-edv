#!/usr/bin/env bash
# Start W transcode workers (one NATS queue group, one durable consumer) on the
# host, or stop them all. MAX_ACK_PENDING is consumer-wide, so it is set to W:
# W workers can then hold W jobs at once.
#
# Usage:  bench/scripts/workers_local.sh start <W>
#         bench/scripts/workers_local.sh stop
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="${TMPDIR:-/tmp}"
BIN="$TMP/pipevid-transcode-worker"

stop() {
	pkill -f "^$BIN" 2>/dev/null || true
	for _ in $(seq 1 20); do pgrep -f "^$BIN" >/dev/null || break; sleep 0.5; done
}

case "${1:-}" in
start)
	w="${2:-1}"
	stop
	(cd "$ROOT/transcode" && go build -o "$BIN" ./cmd/worker)
	for i in $(seq 1 "$w"); do
		MAX_ACK_PENDING="$w" SKIP_BUILD=true WORKER_BIN="$BIN" TEMP_DIR="$TMP/pipevid-transcode-$i" \
			nohup "$ROOT/bench/scripts/worker_local.sh" >"$TMP/pipevid-worker-$i.log" 2>&1 &
		sleep 1
	done
	for _ in $(seq 1 30); do
		[[ "$(grep -l 'Transcode Worker started' "$TMP"/pipevid-worker-*.log 2>/dev/null | wc -l)" -ge "$w" ]] && { echo "$w worker(s) up (MAX_ACK_PENDING=$w)"; exit 0; }
		sleep 1
	done
	echo "workers did not start, see $TMP/pipevid-worker-*.log" >&2
	exit 1
	;;
stop) stop ;;
*) echo "usage: $0 start <W> | stop" >&2; exit 2 ;;
esac
