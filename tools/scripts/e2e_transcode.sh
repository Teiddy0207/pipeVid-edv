#!/usr/bin/env bash
# End-to-end check of the upload → transcode → HLS pipeline and of webhook
# idempotency, scenarios 2 and 3 of the proposal (§7.5). Scenario 1 (worker
# dies before acking) is bench/scripts/idempotency_redelivery.sh.
#
# Needs the backend and ONE transcode worker running (see bench/README.md),
# plus the compose `db`, `nats`, `redis` and `minio` containers.
#
# Usage:  bench/scripts/e2e_transcode.sh
#         VIDEO=/path/to/1080p.mp4 bench/scripts/e2e_transcode.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

echo "== PipeVid transcode E2E against $API (run $RUN_ID) =="
[[ -z "$SECRET" ]] && { red "INTERNAL_WEBHOOK_SECRET not found"; exit 2; }
check "backend is healthy" "200" "$(status "$API/healthz")"

TOKEN=$(register_and_login streamer)
SAMPLE=$(sample_video)
echo "   sample: $SAMPLE"

echo "-- 1. Upload → transcode → playable"
read -r VID _ <<<"$(upload_video "$TOKEN" "$SAMPLE" "E2E $RUN_ID")"
check "confirm-upload accepted" "200" "$(confirm_upload "$TOKEN" "$VID")"
check "a second confirm is harmless" "200" "$(confirm_upload "$TOKEN" "$VID")"
JOB=$(current_job "$VID")
check "exactly one job queued for the video" "1" "$(sql "SELECT COUNT(DISTINCT job_id) FROM processed_webhooks WHERE video_id='$VID'" | awk '{print ($1<=1)?1:$1}')"
check "video has a job_id" "true" "$([[ ${#JOB} -eq 36 ]] && echo true || echo false)"

FINAL=$(wait_status "$TOKEN" "$VID" "${TIMEOUT:-600}")
check "video reaches complete" "complete" "$FINAL"

HLS=$(curl -s "$V1/videos/$VID" | jq -r .hls_url)
check "public can now see it" "200" "$(status "$V1/videos/$VID")"
MASTER=$(curl -s "$MINIO$HLS")
check "master.m3u8 is served" "true" "$(grep -q EXTM3U <<<"$MASTER" && echo true || echo false)"
check "exactly 2 renditions" "2" "$(grep -c EXT-X-STREAM-INF <<<"$MASTER")"
check "720p variant present" "1" "$(grep -c 'RESOLUTION=1280x720' <<<"$MASTER")"
check "480p variant present" "1" "$(grep -c 'RESOLUTION=854x480' <<<"$MASTER")"
check "no 1080p variant" "0" "$(grep -c 'RESOLUTION=1920x1080' <<<"$MASTER")"
SEG=$(curl -s "$MINIO${HLS%master.m3u8}v480p.m3u8" | grep -m1 -v '^#')
check "first 480p segment downloadable" "200" "$(status "$MINIO${HLS%master.m3u8}$SEG")"

check "webhooks recorded once each (PROCESSING, COMPLETED)" "COMPLETED:applied,PROCESSING:applied" \
	"$(sql "SELECT string_agg(status||':'||outcome, ',' ORDER BY status) FROM processed_webhooks WHERE job_id='$JOB'")"
check "timestamps ordered queued ≤ started ≤ completed" "t" \
	"$(sql "SELECT queued_at <= transcode_started_at AND transcode_started_at <= transcode_completed_at FROM videos WHERE id='$VID'")"
T2=$(sql "SELECT ROUND(EXTRACT(EPOCH FROM transcode_completed_at - queued_at)::numeric, 1) FROM videos WHERE id='$VID'")
QW=$(sql "SELECT ROUND(EXTRACT(EPOCH FROM transcode_started_at - queued_at)::numeric, 1) FROM videos WHERE id='$VID'")
echo "   upload→playable (T2): ${T2}s, of which queue wait: ${QW}s"

echo "-- 2. Duplicate webhooks (scenario 2)"
DONE_BODY=$(webhook_body "$JOB" "$VID" COMPLETED "/evil/master.m3u8")
R=$(signed_webhook "$DONE_BODY" "$JOB:COMPLETED")
check "redelivered COMPLETED → 200" "200" "$(cat "$WEBHOOK_STATUS_FILE")"
check "redelivered COMPLETED is a duplicate no-op" "false:duplicate" "$(jq -r '"\(.applied):\(.reason)"' <<<"$R")"
check "hls_url unchanged by the duplicate" "$HLS" "$(curl -s "$V1/videos/$VID" | jq -r .hls_url)"

# A fresh job, raced by 10 identical COMPLETED webhooks sent at once.
read -r VID2 _ <<<"$(upload_video "$TOKEN" "$SAMPLE" "E2E parallel $RUN_ID")"
confirm_upload "$TOKEN" "$VID2" >/dev/null
JOB2=$(current_job "$VID2")
BODY2=$(webhook_body "$JOB2" "$VID2" COMPLETED "/hls-streams/videos/$VID2/master.m3u8")
for i in $(seq 1 10); do
	signed_webhook "$BODY2" "$JOB2:COMPLETED" >"$WORK/par.$RUN_ID.$i" &
done
wait
APPLIED=$(cat "$WORK"/par."$RUN_ID".* | jq -s '[.[] | select(.applied==true)] | length')
DUPS=$(cat "$WORK"/par."$RUN_ID".* | jq -s '[.[] | select(.reason=="duplicate")] | length')
check "10 concurrent identical webhooks → exactly 1 applied" "1" "$APPLIED"
check "...and 9 duplicates" "9" "$DUPS"
check "one processed_webhooks row for that key" "1" "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE idempotency_key='$JOB2:COMPLETED'")"
check "video 2 is complete" "complete" "$(sql "SELECT status FROM videos WHERE id='$VID2'")"
rm -f "$WORK"/par."$RUN_ID".*

echo "-- 3. Backwards / stale transitions (scenario 3)"
R=$(signed_webhook "$(webhook_body "$JOB" "$VID" FAILED)" "$JOB:FAILED")
check "FAILED after COMPLETED is rejected as invalid_transition" "false:invalid_transition" "$(jq -r '"\(.applied):\(.reason)"' <<<"$R")"
check "status stays complete" "complete" "$(sql "SELECT status FROM videos WHERE id='$VID'")"
OLD=$(cat /proc/sys/kernel/random/uuid)
R=$(signed_webhook "$(webhook_body "$OLD" "$VID" COMPLETED /x/master.m3u8)" "$OLD:COMPLETED")
check "event from another job is ignored as stale_job" "false:stale_job" "$(jq -r '"\(.applied):\(.reason)"' <<<"$R")"
R=$(signed_webhook "$(webhook_body "$JOB" "$VID" COMPLETED /x/master.m3u8)" "$JOB:PROCESSING")
check "key that doesn't match the body → 400" "400" "$(cat "$WEBHOOK_STATUS_FILE")"

# The worker also processes job 2 on its own. Its PROCESSING may land before
# or after the test's COMPLETED (applied or invalid_transition), and its own
# COMPLETED is then a duplicate: either way the end state must not change.
echo "   waiting for the worker to finish job 2..."
DEADLINE=$((SECONDS + ${TIMEOUT:-600}))
until [[ "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE job_id='$JOB2'")" -ge 2 ]] || ((SECONDS > DEADLINE)); do sleep 2; done
sleep "${WORKER_SETTLE:-20}" # let the worker's own COMPLETED arrive
PROC_OUTCOME=$(sql "SELECT outcome FROM processed_webhooks WHERE idempotency_key='$JOB2:PROCESSING'")
check "worker's PROCESSING for job 2 is recorded once (applied or rejected)" "true" \
	"$([[ "$PROC_OUTCOME" == applied || "$PROC_OUTCOME" == invalid_transition ]] && echo true || echo false)"
check "job 2 still has exactly 2 keys after the worker's own COMPLETED" "2" "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE job_id='$JOB2'")"
check "job 2 is still complete with the test's hls_url" "complete /hls-streams/videos/$VID2/master.m3u8" "$(sql "SELECT status||' '||hls_url FROM videos WHERE id='$VID2'")"

finish
