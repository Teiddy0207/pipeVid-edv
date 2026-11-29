#!/usr/bin/env bash
# Failure analysis: what happens to jobs when NATS goes away (proposal §4.4,
# "điểm hỏng"). Needs the backend (async mode) and ONE worker running:
#   bench/scripts/backend_local.sh start && bench/scripts/workers_local.sh start 1
#
#   S1  NATS down when the upload is confirmed  → API must answer 503 and leave
#       the video retryable; after NATS is back the same confirm succeeds.
#   S2  NATS down while a worker is transcoding → the result still reaches the
#       backend (HTTP webhook, not NATS); the un-acked job is redelivered after
#       recovery and its duplicate webhook changes nothing.
#   S3  NATS restarts with jobs still waiting in the stream → none lost, each
#       finished once (JetStream file storage + durable consumer).
#
# Everything is timestamped into bench/results/nats_outage.log.
#
# Usage:  bench/scripts/nats_outage.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

NATS_CONTAINER="${NATS_CONTAINER:-nats}"
SHORT="${SHORT:-$ROOT/bench/media/test_1080p_30s.mp4}"
LONG="${LONG:-$ROOT/bench/media/test_1080p_120s.mp4}"
WORKER_LOG="${WORKER_LOG:-${TMPDIR:-/tmp}/pipevid-worker-1.log}"
LOG="$ROOT/bench/results/nats_outage.log"
mkdir -p "$ROOT/bench/results"
exec > >(tee "$LOG") 2>&1

note() { echo "[$(date +%T.%3N)] $*"; }
# WORKER_CONTAINER set = run against the docker-compose (prod) stack: the worker
# is a container and NATS exposes no monitoring port, so readiness comes from
# the NATS log line of the current start.
WORKER_CONTAINER="${WORKER_CONTAINER:-}"
nats_up_wait() {
	for _ in $(seq 1 60); do
		if [[ -n "$WORKER_CONTAINER" ]]; then
			docker logs --since "$(docker inspect -f '{{.State.StartedAt}}' "$NATS_CONTAINER")" "$NATS_CONTAINER" 2>&1 | grep -q 'Server is ready' && return 0
		else
			[[ "$(curl -s -o /dev/null -w '%{http_code}' localhost:8223/healthz)" == 200 ]] && return 0
		fi
		sleep 1
	done
	return 1
}
worker_running() {
	if [[ -n "$WORKER_CONTAINER" ]]; then
		[[ "$(docker inspect -f '{{.State.Running}}' "$WORKER_CONTAINER" 2>/dev/null)" == true ]]
	else
		pgrep -f '^.*/pipevid-transcode-worker' >/dev/null
	fi
}
worker_log() { if [[ -n "$WORKER_CONTAINER" ]]; then docker logs "$WORKER_CONTAINER" 2>&1; else cat "$WORKER_LOG"; fi; }
vstatus() { sql "SELECT status FROM videos WHERE id='$1'"; }
keys() { sql "SELECT COALESCE(string_agg(status||':'||outcome, ',' ORDER BY status),'-') FROM processed_webhooks WHERE job_id='$1'"; }

echo "== NATS outage analysis against $API (run $RUN_ID) =="
check "backend is healthy" "200" "$(status "$API/healthz")"
check "a worker is running" "true" "$(worker_running && echo true || echo false)"
TOKEN=$(register_and_login natsout)

echo
echo "-- S1: NATS down when the upload is confirmed"
read -r V1ID _ <<<"$(upload_video "$TOKEN" "$SHORT" "S1 $RUN_ID")"
note "video $V1ID uploaded; status=$(vstatus "$V1ID")"
note "docker stop $NATS_CONTAINER"; docker stop "$NATS_CONTAINER" >/dev/null
CODE=$(confirm_upload "$TOKEN" "$V1ID")
note "confirm-upload with NATS down → HTTP $CODE; status=$(vstatus "$V1ID"); job=$(current_job "$V1ID")"
check "API answers 503 instead of accepting a job it cannot queue" "503" "$CODE"
check "video is not left stuck in a queued state" "pending" "$(vstatus "$V1ID")"
note "docker start $NATS_CONTAINER"; docker start "$NATS_CONTAINER" >/dev/null
T_UP=$SECONDS; nats_up_wait; note "NATS healthy again after $((SECONDS - T_UP)) s"
RECOVER=-1
for i in $(seq 1 60); do
	CODE=$(confirm_upload "$TOKEN" "$V1ID")
	if [[ "$CODE" == 200 ]]; then RECOVER=$((SECONDS - T_UP)); break; fi
	sleep 1
done
note "confirm-upload accepted again $RECOVER s after NATS restarted (attempt $i)"
check "the same video can be confirmed once NATS is back" "true" "$([[ $RECOVER -ge 0 ]] && echo true || echo false)"
check "…and is transcoded" "complete" "$(wait_status "$TOKEN" "$V1ID" 240)"
check "exactly one job, two webhook keys" "COMPLETED:applied,PROCESSING:applied" "$(keys "$(current_job "$V1ID")")"

echo
echo "-- S2: NATS down while the worker is transcoding (120 s clip)"
read -r V2ID _ <<<"$(upload_video "$TOKEN" "$LONG" "S2 $RUN_ID")"
check "confirm accepted" "200" "$(confirm_upload "$TOKEN" "$V2ID")"
J2=$(current_job "$V2ID")
for _ in $(seq 1 60); do [[ "$(vstatus "$V2ID")" == processing ]] && break; sleep 0.5; done
note "job $J2 is $(vstatus "$V2ID"); docker stop $NATS_CONTAINER"
docker stop "$NATS_CONTAINER" >/dev/null
T_DOWN=$SECONDS
check "video still completes while NATS is down (result goes over HTTP)" "complete" "$(wait_status "$TOKEN" "$V2ID" 180)"
note "completed $((SECONDS - T_DOWN)) s after NATS went down; keys=$(keys "$J2")"
HLS_BEFORE=$(curl -s "$V1/videos/$V2ID" | jq -r .hls_url)
note "docker start $NATS_CONTAINER"; docker start "$NATS_CONTAINER" >/dev/null; nats_up_wait
note "waiting for NATS to redeliver the un-acked job (AckWait 60 s)…"
sleep 100
note "worker log lines for job $J2:"
worker_log | grep "$J2" | cut -c1-230 | sed 's/^/    /'
check "still exactly one job, two webhook keys (duplicate webhook did not add a record)" "COMPLETED:applied,PROCESSING:applied" "$(keys "$J2")"
check "video unchanged and playable" "$HLS_BEFORE" "$(curl -s "$V1/videos/$V2ID" | jq -r .hls_url)"
check "one video row" "1" "$(sql "SELECT COUNT(*) FROM videos WHERE id='$V2ID'")"

echo
echo "-- S3: NATS restarts with jobs waiting in the stream (4 × 30 s clip, 1 worker)"
IDS=()
for i in 1 2 3 4; do
	read -r V _ <<<"$(upload_video "$TOKEN" "$SHORT" "S3-$i $RUN_ID")"
	IDS+=("$V")
done
for V in "${IDS[@]}"; do confirm_upload "$TOKEN" "$V" >/dev/null; done
note "4 jobs confirmed; statuses: $(for V in "${IDS[@]}"; do vstatus "$V"; done | tr '\n' ' ')"
sleep 12
note "docker restart $NATS_CONTAINER (while job 1 runs and 2–4 wait)"
docker restart "$NATS_CONTAINER" >/dev/null; nats_up_wait
ALL=complete
for V in "${IDS[@]}"; do
	S=$(wait_status "$TOKEN" "$V" 360)
	note "video $V → $S, keys=$(keys "$(current_job "$V")")"
	[[ "$S" == complete ]] || ALL=$S
done
check "all 4 jobs survive the NATS restart" "complete" "$ALL"
check "no job produced a duplicate record" "4" "$(sql "SELECT COUNT(DISTINCT video_id) FROM processed_webhooks WHERE job_id IN ($(for V in "${IDS[@]}"; do printf "'%s'," "$(current_job "$V")"; done | sed 's/,$//'))")"

finish
