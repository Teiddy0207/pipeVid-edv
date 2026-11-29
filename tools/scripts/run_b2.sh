#!/usr/bin/env bash
# B2: view counter at 100 / 500 / 1000 req/s — Redis INCR + batch flush versus
# one UPDATE per view straight into Postgres. For every level it checks what
# the load generator sent against what the system holds afterwards, and times
# how long the database takes to reflect all views.
#
#   recorded  = requests the API answered "recorded": true   (k6, ground truth:
#               every request is a distinct viewer, so 1 request = 1 view)
#   counted   = (videos.views + Redis pending + in-flight batch) after − before
#   lost      = recorded − counted                           (must be 0)
#   db_lag_s  = from the last request until videos.views holds every view
#               (Redis mode: the wait for the next sync tick; direct: ~0)
#
# Usage:  bench/scripts/run_b2.sh [redis|direct|both]
#         RATES="100 500 1000" DURATION=30s bench/scripts/run_b2.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
source bench/scripts/lib.sh

RATES="${RATES:-100 500 1000}"
DURATION="${DURATION:-30s}"
SECS="${DURATION%s}"
SYNC_INTERVAL="${VIEW_SYNC_INTERVAL:-2m}"
FLUSH_TIMEOUT="${FLUSH_TIMEOUT:-300}"
WHICH="${1:-both}"
K6="${K6:-$ROOT/bench/k6/k6}"
BENCH="${PIPEBENCH:-$ROOT/bench/cmd/pipebench/pipebench}"
RES="$ROOT/bench/results"
mkdir -p "$RES"
(cd bench/cmd/pipebench && go build -o pipebench .)

VIDEO_ID="${VIDEO_ID:-$(sql "SELECT id FROM videos WHERE status='complete' AND visibility='public' AND title LIKE 'bench%' ORDER BY created_at LIMIT 1")}"
[[ -z "$VIDEO_ID" ]] && { echo "no public complete video to count views on (run run_b1.sh first or set VIDEO_ID)" >&2; exit 2; }
echo "counting views on video $VIDEO_ID"

rds() { docker exec redis redis-cli "$@"; }
db_views() { sql "SELECT views FROM videos WHERE id='$VIDEO_ID'"; }
total_now() { # synced + pending in Redis + claimed by a running sync
	local d p i
	d=$(db_views); p=$(rds GET "video_views:$VIDEO_ID"); i=$(rds HGET view_sync:inflight "$VIDEO_ID")
	echo $((d + ${p:-0} + ${i:-0}))
}

run_mode() { # run_mode <redis|direct_db>
	local mode=$1 rate n tickets before db_before out t_end after counted recorded lag deadline db_now
	if [[ "$mode" == direct_db ]]; then
		bench/scripts/viewsync_local.sh stop
		bench/scripts/backend_local.sh start --view-direct-db
	else
		bench/scripts/backend_local.sh start
		VIEW_SYNC_INTERVAL="$SYNC_INTERVAL" bench/scripts/viewsync_local.sh start
	fi
	for rate in $RATES; do
		n=$((rate * SECS + rate * SECS / 20 + 50))
		tickets="$WORK/tickets_${mode}_${rate}.json"
		"$BENCH" tickets -video "$VIDEO_ID" -n "$n" -out "$tickets" || { echo "tickets failed"; continue; }

		# let the previous level's counters settle, then snapshot
		sleep 3
		before=$(total_now); db_before=$(db_views)
		out="$RES/b2_k6_${mode}_${rate}.json"
		"$BENCH" sample -d "$((SECS + 2))s" >"$WORK/res_${mode}_${rate}.json" &
		local sp=$!
		"$K6" run --quiet -e RATE="$rate" -e DURATION="$DURATION" -e VIDEO_ID="$VIDEO_ID" -e TICKETS_FILE="$tickets" -e OUT="$out" -e RUN_ID="${mode}-${rate}-$RANDOM" bench/k6/views.js
		t_end=$(date +%s.%N)
		wait "$sp"
		after=$(total_now)
		counted=$((after - before))
		recorded=$(jq -r .recorded "$out")

		lag=-1; deadline=$((SECONDS + FLUSH_TIMEOUT))
		while ((SECONDS < deadline)); do
			db_now=$(db_views)
			if ((db_now - db_before >= recorded)); then
				lag=$(awk -v a="$(date +%s.%N)" -v b="$t_end" 'BEGIN{printf "%.1f", a-b}')
				break
			fi
			sleep 1
		done
		jq -c --arg mode "$mode" --argjson counted "$counted" --argjson before "$before" --argjson after "$after" \
			--argjson lag "$lag" --argjson sync "$(awk -v s="$SYNC_INTERVAL" 'BEGIN{if (s ~ /m$/) {sub(/m$/,"",s); print s*60} else {sub(/s$/,"",s); print s+0}}')" \
			--slurpfile res "$WORK/res_${mode}_${rate}.json" \
			'{kind:"B2", mode:$mode, ts:(now|todate)} + . + {counted:$counted, lost:(.recorded-$counted), total_before:$before, total_after:$after, db_lag_s:$lag, sync_interval_s:(if $mode=="redis" then $sync else 0 end), resources:$res[0]}' \
			"$out" >>"$RES/b2_${mode}.jsonl"
		echo "[$mode ${rate}/s] recorded=$recorded counted=$counted lost=$((recorded - counted)) db_lag=${lag}s  $(jq -r '"p95=\(.latency_ms.p95)ms rps=\(.achieved_rps) non200=\(.non_200) dropped=\(.dropped_iterations)"' "$out")"
	done
}

if [[ "$WHICH" == redis || "$WHICH" == both ]]; then run_mode redis; fi
if [[ "$WHICH" == direct || "$WHICH" == both ]]; then run_mode direct_db; fi
bench/scripts/viewsync_local.sh stop
bench/scripts/backend_local.sh stop
echo "results in $RES"
