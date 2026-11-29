#!/usr/bin/env bash
# B4 (+ the NATS queue-group upgrade of §3.2): the same batch of jobs with 1, 2
# and 3 workers on one consumer; CPU / RAM and throughput per worker count.
# Also takes the B3 HLS-fetch measurement on one of the produced videos.
#
# Usage:  bench/scripts/run_b4.sh
#         N=20 WORKERS="1 2 3" CLIP=bench/media/test_1080p_30s.mp4 bench/scripts/run_b4.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
source bench/scripts/lib.sh
N="${N:-20}"
WORKERS="${WORKERS:-1 2 3}"
CLIP="${CLIP:-bench/media/test_1080p_30s.mp4}"
COOLDOWN="${COOLDOWN:-20}"
BENCH="${PIPEBENCH:-$ROOT/bench/cmd/pipebench/pipebench}"
RES="$ROOT/bench/results"
mkdir -p "$RES"
(cd bench/cmd/pipebench && go build -o pipebench .)

bench/scripts/backend_local.sh start
for w in $WORKERS; do
	bench/scripts/workers_local.sh start "$w"
	"$BENCH" transcode -n "$N" -file "$CLIP" -label queue -workers "$w" -kind B4 >>"$RES/b4_workers.jsonl" || echo "run workers=$w failed"
	sleep "$COOLDOWN"
done

VID=$(sql "SELECT id FROM videos WHERE status='complete' AND visibility='public' AND title LIKE 'bench queue%' ORDER BY created_at DESC LIMIT 1")
[[ -n "$VID" ]] && "$BENCH" hls -video "$VID" -n 100 >>"$RES/b3_hls.jsonl"

bench/scripts/workers_local.sh stop
bench/scripts/backend_local.sh stop
echo "results in $RES"
