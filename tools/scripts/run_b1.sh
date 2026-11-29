#!/usr/bin/env bash
# B1 + B3-latency + B4(1 worker): queue vs synchronous, 1/5/10/20/30/50
# concurrent jobs of the same clip. One JSON line per run goes to
# bench/results/b1_<label>.jsonl; the whole thing takes ~45 min on a laptop.
#
# Usage:  bench/scripts/run_b1.sh [queue|sync|both]
#         CLIP=bench/media/test_1080p_30s.mp4 LEVELS="1 5 10 20 30 50" bench/scripts/run_b1.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
CLIP="${CLIP:-bench/media/test_1080p_30s.mp4}"
LONG_CLIP="${LONG_CLIP:-bench/media/test_1080p_120s.mp4}"
LEVELS="${LEVELS:-1 5 10 20 30 50}"
LONG_LEVELS="${LONG_LEVELS:-1 5}"
COOLDOWN="${COOLDOWN:-20}"
WHICH="${1:-both}"
BENCH="${PIPEBENCH:-$ROOT/bench/cmd/pipebench/pipebench}"
RES="$ROOT/bench/results"
mkdir -p "$RES"

(cd bench/cmd/pipebench && go build -o pipebench .)

run_matrix() { # run_matrix <label> <workers>
	local label=$1 workers=$2 n
	for n in $LEVELS; do
		"$BENCH" transcode -n "$n" -file "$CLIP" -label "$label" -workers "$workers" -kind B1 >>"$RES/b1_$label.jsonl" || echo "run n=$n failed"
		sleep "$COOLDOWN"
	done
	for n in $LONG_LEVELS; do
		"$BENCH" transcode -n "$n" -file "$LONG_CLIP" -label "$label" -workers "$workers" -kind B1-120s >>"$RES/b1_$label.jsonl" || echo "run n=$n (120 s clip) failed"
		sleep "$COOLDOWN"
	done
}

if [[ "$WHICH" == queue || "$WHICH" == both ]]; then
	bench/scripts/backend_local.sh start
	bench/scripts/workers_local.sh start 1
	run_matrix queue 1
fi
if [[ "$WHICH" == sync || "$WHICH" == both ]]; then
	bench/scripts/workers_local.sh stop
	bench/scripts/backend_local.sh start --sync
	run_matrix sync 0
fi
bench/scripts/workers_local.sh stop
bench/scripts/backend_local.sh stop
echo "results in $RES"
