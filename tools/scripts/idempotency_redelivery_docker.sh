#!/usr/bin/env bash
# idempotency_redelivery.sh for the docker-compose (prod) stack: the worker
# sends the COMPLETED webhook and dies before acking; NATS redelivers the job
# after AckWait to the normal worker, whose webhooks must then be no-ops.
#
# The faulty worker is a one-off container of the SAME image as the prod
# worker, with the prod worker's environment plus FAULT_EXIT_BEFORE_ACK=true.
# The prod worker is stopped meanwhile so the faulty one gets the job, then
# started again to receive the redelivery. AckWait stays the prod value
# (default 60 s) so the durable consumer's config is not changed.
#
#   API=http://127.0.0.1:8080 DB_CONTAINER=pipevid-db-1 \
#   WORKER_CONTAINER=pipevid-transcode-worker-1 VIDEO=bench/media/test_1080p_30s.mp4 \
#   bash bench/scripts/idempotency_redelivery_docker.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

WORKER_CONTAINER="${WORKER_CONTAINER:-pipevid-transcode-worker-1}"
FAULTY="f2-faulty-worker-$RUN_ID"
IMAGE=$(docker inspect -f '{{.Config.Image}}' "$WORKER_CONTAINER")
NET=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "$WORKER_CONTAINER")
ENVF="$WORK/f2.env.$RUN_ID"
docker inspect "$WORKER_CONTAINER" --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$ENVF"
chmod 600 "$ENVF"
note() { echo "   [$(date +%T.%3N)] $*"; }

echo "== F2 docker: worker dies after the webhook, before the ack (image $IMAGE, run $RUN_ID) =="
check "backend is healthy" "200" "$(status "$API/healthz")"
# The faulty worker must receive OUR job: wait until no earlier job is still
# queued or running (a leftover job would be delivered to it first).
DEADLINE=$((SECONDS + 600))
until [[ "$(sql "SELECT COUNT(*) FROM videos WHERE status='processing'")" == 0 ]] || ((SECONDS > DEADLINE)); do sleep 5; done
check "no earlier job is still queued or running" 0 "$(sql "SELECT COUNT(*) FROM videos WHERE status='processing'")"
sleep 65 # > AckWait: an un-acked leftover message is redelivered and finished first
TOKEN=$(register_and_login redelivery)
read -r VID _ <<<"$(upload_video "$TOKEN" "$(sample_video)" "Redelivery $RUN_ID")"

note "docker stop $WORKER_CONTAINER (so the faulty worker gets the job)"
docker stop "$WORKER_CONTAINER" >/dev/null
docker run -d --name "$FAULTY" --network "$NET" --env-file "$ENVF" -e FAULT_EXIT_BEFORE_ACK=true "$IMAGE" >/dev/null
sleep 3
check "confirm-upload accepted" "200" "$(confirm_upload "$TOKEN" "$VID")"
JOB=$(current_job "$VID")
note "job $JOB"

CODE=$(docker wait "$FAULTY")
note "faulty worker exited with code $CODE; its log:"
docker logs "$FAULTY" 2>&1 | grep -E "$JOB|FAULT" | cut -c1-260 | sed 's/^/      /'
check "faulty worker exited at the fault point (code 3)" "3" "$CODE"
check "the webhook landed before the crash: video complete" "complete" "$(sql "SELECT status FROM videos WHERE id='$VID'")"
check "2 keys recorded before the crash" "2" "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE job_id='$JOB'")"
HLS_BEFORE=$(sql "SELECT hls_url FROM videos WHERE id='$VID'")
docker rm "$FAULTY" >/dev/null; rm -f "$ENVF"

SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
note "docker start $WORKER_CONTAINER; NATS should redeliver after AckWait"
docker start "$WORKER_CONTAINER" >/dev/null
DEADLINE=$((SECONDS + ${TIMEOUT:-300}))
until docker logs --since "$SINCE" "$WORKER_CONTAINER" 2>&1 | grep -q "Transcode job completed.*\"jobID\": \"$JOB\"" || ((SECONDS > DEADLINE)); do sleep 1; done
LOG2=$(docker logs --since "$SINCE" "$WORKER_CONTAINER" 2>&1)
note "normal worker log for the job:"
grep "$JOB" <<<"$LOG2" | cut -c1-260 | sed 's/^/      /'

check "job was redelivered (attempt 2)" "1" "$(grep -c "Received transcode job.*\"jobID\": \"$JOB\".*\"attempt\": 2" <<<"$LOG2")"
check "redelivered COMPLETED was a duplicate no-op" "1" "$(grep -c "COMPLETED webhook was a no-op.*\"jobID\": \"$JOB\".*duplicate" <<<"$LOG2")"
check "redelivered job was acked" "1" "$(grep -c "Transcode job completed.*\"jobID\": \"$JOB\"" <<<"$LOG2")"
check "still exactly 2 keys (no duplicate records)" "2" "$(sql "SELECT COUNT(*) FROM processed_webhooks WHERE job_id='$JOB'")"
check "both keys applied once" "COMPLETED:applied,PROCESSING:applied" "$(sql "SELECT string_agg(status||':'||outcome, ',' ORDER BY status) FROM processed_webhooks WHERE job_id='$JOB'")"
check "final status still complete" "complete" "$(sql "SELECT status FROM videos WHERE id='$VID'")"
check "hls_url unchanged" "$HLS_BEFORE" "$(sql "SELECT hls_url FROM videos WHERE id='$VID'")"
check "still one video row" "1" "$(sql "SELECT COUNT(*) FROM videos WHERE title='Redelivery $RUN_ID'")"
finish
