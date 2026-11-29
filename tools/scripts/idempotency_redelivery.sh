#!/usr/bin/env bash
# Scenario 1 of the proposal (§7.5): the worker delivers the COMPLETED
# webhook and dies before acking. NATS redelivers the job after AckWait, a
# fresh worker redoes it and resends the same webhooks — which must be no-ops.
#
# Needs the backend running and NO other transcode worker (this script starts
# and stops its own). ACK_WAIT is shortened so the redelivery happens quickly.
#
# Usage:  bench/scripts/idempotency_redelivery.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

export ACK_WAIT="${ACK_WAIT:-20s}"
WORKER_BIN="${WORKER_BIN:-$WORK/pipevid-transcode-worker}"
(cd "$ROOT/transcode" && go build -o "$WORKER_BIN" ./cmd/worker) || exit 2
export SKIP_BUILD=true WORKER_BIN TEMP_DIR="$WORK/transcode-tmp"

echo "== Scenario 1: worker dies after the webhook, before the ack (AckWait $ACK_WAIT, run $RUN_ID) =="
check "backend is healthy" "200" "$(status "$API/healthz")"

TOKEN=$(register_and_login redelivery)
read -r VID _ <<<"$(upload_video "$TOKEN" "$(sample_video)" "Redelivery $RUN_ID")"

LOG1="$WORK/worker-fault.$RUN_ID.log"
LOG2="$WORK/worker-restart.$RUN_ID.log"

FAULT_EXIT_BEFORE_ACK=true "$ROOT/bench/scripts/worker_local.sh" >"$LOG1" 2>&1 &
FAULTY=$!
sleep 2
check "confirm-upload accepted" "200" "$(confirm_upload "$TOKEN" "$VID")"
JOB=$(current_job "$VID")

wait "$FAULTY"
check "faulty worker exited at the fault point (code 3)" "3" "$?"
check "the webhook landed before the crash: video complete" "complete" "$(sql "SELECT status FROM videos WHERE id='$VID'")"
check "2 keys recorded before the crash" "2" "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE job_id='$JOB'")"
HLS_BEFORE=$(sql "SELECT hls_url FROM videos WHERE id='$VID'")

echo "   restarting a normal worker; NATS should redeliver after $ACK_WAIT..."
"$ROOT/bench/scripts/worker_local.sh" >"$LOG2" 2>&1 &
WORKER=$!
DEADLINE=$((SECONDS + ${TIMEOUT:-300}))
until grep -q "\"jobID\": \"$JOB\".*Transcode job completed\|Transcode job completed.*\"jobID\": \"$JOB\"" "$LOG2" || ((SECONDS > DEADLINE)); do sleep 1; done
kill "$WORKER" 2>/dev/null
wait "$WORKER" 2>/dev/null

check "job was redelivered (attempt 2)" "1" "$(grep -c "Received transcode job.*\"jobID\": \"$JOB\".*\"attempt\": 2" "$LOG2")"
check "redelivered COMPLETED was a duplicate no-op" "1" "$(grep -c "COMPLETED webhook was a no-op.*\"jobID\": \"$JOB\".*duplicate" "$LOG2")"
check "redelivered job was acked" "1" "$(grep -c "Transcode job completed.*\"jobID\": \"$JOB\"" "$LOG2")"
check "still exactly 2 keys (no duplicate records)" "2" "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE job_id='$JOB'")"
check "both keys applied once" "COMPLETED:applied,PROCESSING:applied" "$(sql "SELECT string_agg(status||':'||outcome, ',' ORDER BY status) FROM processed_webhooks WHERE job_id='$JOB'")"
check "final status still complete" "complete" "$(sql "SELECT status FROM videos WHERE id='$VID'")"
check "hls_url unchanged" "$HLS_BEFORE" "$(sql "SELECT hls_url FROM videos WHERE id='$VID'")"
check "still one video row" "1" "$(sql "SELECT COUNT(*) FROM videos WHERE title='Redelivery $RUN_ID'")"

echo "   worker logs: $LOG1 $LOG2"
finish
