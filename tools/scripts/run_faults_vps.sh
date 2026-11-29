#!/usr/bin/env bash
# Fault scenarios that were only run locally before, now on the deployed VPS stack
# (GVHD 22/11 §3.4, B3). Run from /opt/pipevid:
#   bash bench/scripts/run_faults_vps.sh [reps=3]
#
#   L. live-agg dies after COMMIT, before XACK (3 reps): prod live-agg is stopped, a
#      container of the same image with LIVE_AGG_FAULT_EXIT_BEFORE_ACK=true takes the
#      stream and exits after its first committed batch; prod live-agg is started
#      again and must XAUTOCLAIM the pending entry without counting it twice.
#      Load: 200 chats + 2.000 hearts from 4 accounts via a bench backend
#      (rate limit off, 127.0.0.1:18082) — the public site keeps its limits.
#   S. Webhook signature on the running backend: wrong secret, tampered body, missing
#      headers, timestamp 10 min old / 10 min ahead, garbage → 401; valid → not 401.
#   D. DLQ end to end: upload a file that is not a video; the worker fails MAX_DELIVER
#      times, dead-letters the job, the backend marks the video failed and notifies
#      the owner once.
set -uo pipefail
cd /opt/pipevid
REPS=${1:-3}
E="${OUTDIR:-/opt/pipevid/evidence/faults-$(date +%Y%m%d)}"; mkdir -p "$E"
export API=http://127.0.0.1:8080 DB_CONTAINER=pipevid-db-1 ENV_FILE=/opt/pipevid/secrets.env
source bench/scripts/lib.sh >/dev/null 2>&1
log() { echo "[$(date '+%F %T')] $*" | tee -a "$E/run.log"; }
APP_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-app-1)
AGG_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-live-agg-1)
APPENV=$(mktemp); AGGENV=$(mktemp); chmod 600 "$APPENV" "$AGGENV"
docker inspect pipevid-app-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$APPENV"
docker inspect pipevid-live-agg-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$AGGENV"
SECRET=$(grep '^INTERNAL_WEBHOOK_SECRET=' "$APPENV" | cut -d= -f2-)
FF=/opt/pipevid/bench/ffmpeg-static
cleanup() { docker rm -f bench-live bench-liveagg-fault >/dev/null 2>&1; docker start pipevid-live-agg-1 >/dev/null 2>&1; rm -f "$APPENV" "$AGGENV"; }
trap cleanup EXIT
{
	echo "# fault run — $(date -Is) on $(hostname)"
	echo "app image: $APP_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$APP_IMG")"
	echo "live-agg image: $AGG_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$AGG_IMG")"
	echo "worker image: $(docker inspect -f '{{.Config.Image}}' pipevid-transcode-worker-1)"
} >"$E/00_setup.txt"

# ------------------------------------------------------------------ L. live-agg crash
docker rm -f bench-live >/dev/null 2>&1
docker run -d --name bench-live --network pipevid_default -p 127.0.0.1:18082:8080 --env-file "$APPENV" -e RATE_LIMIT_ENABLED=false "$APP_IMG" >/dev/null
for _ in $(seq 1 60); do curl -sf -o /dev/null http://127.0.0.1:18082/healthz && break; sleep 1; done
for rep in $(seq 1 "$REPS"); do
	log "L rep $rep: stop prod live-agg, start fault live-agg"
	docker stop pipevid-live-agg-1 >/dev/null
	docker rm -f bench-liveagg-fault >/dev/null 2>&1
	docker run -d --name bench-liveagg-fault --network pipevid_default --env-file "$AGGENV" \
		-e LIVE_AGG_FAULT_EXIT_BEFORE_ACK=true -e LIVE_AGG_CONSUMER=fault-$rep "$AGG_IMG" >/dev/null
	t0=$(date +%s)
	docker run --rm --name bench-live-load --network host -e API=http://127.0.0.1:18082 -e RTMP=rtmp://127.0.0.1:1935/live \
		-e CONCURRENCY=20 -e CONVERGE_TIMEOUT_MS=240000 \
		-v /opt/pipevid/bench/scripts:/s:ro -v "$FF":/usr/local/bin/ffmpeg:ro node:22-alpine \
		node /s/live_events_check.mjs 200 2000 4 >"$E/L_rep$rep.log" 2>&1 &
	LOAD=$!
	code=$(timeout 180 docker wait bench-liveagg-fault 2>/dev/null || echo timeout)
	t1=$(date +%s)
	log "  fault live-agg exited with code $code after $((t1 - t0)) s"
	docker logs bench-liveagg-fault >"$E/L_rep${rep}_fault_liveagg.log" 2>&1
	sleep 3
	log "  start prod live-agg again"
	since=$(date -Is); docker start pipevid-live-agg-1 >/dev/null
	wait $LOAD; rc=$?
	t2=$(date +%s)
	log "  load script exit $rc, $((t2 - t1)) s after the fault; $(grep -E 'converge|hearts |chat_messages|unique' "$E/L_rep$rep.log" | tr -s ' ' | tr '\n' ';')"
	docker logs --since "$since" pipevid-live-agg-1 >"$E/L_rep${rep}_prod_liveagg.log" 2>&1
	tail -1 "$E/L_rep$rep.log" | grep '^{' | sed "s/^{/{\"rep\":$rep,\"fault_exit\":\"$code\",/" >>"$E/L_liveagg_crash.jsonl"
	sleep 45
done
docker rm -f bench-liveagg-fault >/dev/null 2>&1

# ------------------------------------------------------------------ S. webhook signature
W=http://127.0.0.1:18082/internal/webhooks/transcode
VID=00000000-0000-0000-0000-000000000000; JOB=00000000-0000-0000-0000-000000000001
BODY="{\"schema_version\":1,\"job_id\":\"$JOB\",\"video_id\":\"$VID\",\"status\":\"PROCESSING\"}"
KEY="$JOB:PROCESSING"
sig() { printf '%s.%s' "$1" "$2" | openssl dgst -sha256 -hmac "$3" -hex | awk '{print $NF}'; }
post() { curl -s -o /dev/null -w '%{http_code}' -X POST "$W" -H 'Content-Type: application/json' -H "Idempotency-Key: $KEY" "$@"; }
now=$(date +%s)
{
	echo "== Webhook signature on the deployed backend image ($APP_IMG) — $(date -Is) =="
	echo "valid signature (control; body points to no video, so anything but 401 means the signature passed): $(post -H "X-Timestamp: $now" -H "X-Signature: $(sig "$now" "$BODY" "$SECRET")" -d "$BODY")"
	echo "wrong secret: $(post -H "X-Timestamp: $now" -H "X-Signature: $(sig "$now" "$BODY" wrong-secret)" -d "$BODY")"
	echo "tampered body (signed PROCESSING, sent COMPLETED): $(post -H "X-Timestamp: $now" -H "X-Signature: $(sig "$now" "$BODY" "$SECRET")" -d "${BODY/PROCESSING/COMPLETED}")"
	echo "missing signature headers: $(post -d "$BODY")"
	old=$((now - 600)); echo "timestamp 10 min old (replay): $(post -H "X-Timestamp: $old" -H "X-Signature: $(sig "$old" "$BODY" "$SECRET")" -d "$BODY")"
	fut=$((now + 600)); echo "timestamp 10 min ahead: $(post -H "X-Timestamp: $fut" -H "X-Signature: $(sig "$fut" "$BODY" "$SECRET")" -d "$BODY")"
	echo "garbage timestamp: $(post -H "X-Timestamp: abc" -H "X-Signature: $(sig abc "$BODY" "$SECRET")" -d "$BODY")"
} | tee "$E/S_webhook_signature.log"
docker rm -f bench-live >/dev/null 2>&1

# ------------------------------------------------------------------ D. DLQ end to end
log "D: DLQ end to end"
EMAIL="dlq_$RUN_ID@bench.test"
json_post "$V1/auth/register" "{\"username\":\"dlq_$RUN_ID\",\"email\":\"$EMAIL\",\"password\":\"password123\"}" >/dev/null
TOKEN=$(json_post "$V1/auth/login" "{\"email\":\"$EMAIL\",\"password\":\"password123\"}" | jq -r .token)
head -c 2000000 /dev/urandom >"$E/not_a_video.mp4"
read -r VID _ < <(upload_video "$TOKEN" "$E/not_a_video.mp4" "Kiểm thử DLQ: tệp không phải video")
rm -f "$E/not_a_video.mp4"
since=$(date -Is); t0=$(date +%s)
{
	echo "== DLQ end to end — $(date -Is); account $EMAIL; video $VID =="
	echo "input: 2 MB of random bytes uploaded as clip.mp4 (not a video)"
	echo "confirm-upload: HTTP $(confirm_upload "$TOKEN" "$VID")"
	st=$(wait_status "$TOKEN" "$VID" 600); t1=$(date +%s)
	echo "final status: $st after $((t1 - t0)) s"
	JOB=$(current_job "$VID")
	echo "job: $JOB"
	echo "-- worker log for the job:"
	docker logs --since "$since" pipevid-transcode-worker-1 2>&1 | grep "$JOB" | cut -c1-260
	echo "-- backend log (DLQ):"
	docker logs --since "$since" pipevid-app-1 2>&1 | grep -i -E "dlq|dead" | cut -c1-260
	echo "-- DB: video row"
	sql "SELECT status, transcode_completed_at IS NULL AS no_completed_at FROM videos WHERE id='$VID'" 2>&1
	echo "-- DB: processed_webhooks for the job"
	sql "SELECT idempotency_key FROM processed_webhooks WHERE video_id::text='$VID' ORDER BY 1" 2>&1
	echo "-- owner notifications:"
	curl -s "$V1/notifications/" -H "Authorization: Bearer $TOKEN" | jq -c '[.data[]? // .[]? | {type, title, message}]' 2>&1 | cut -c1-400
} 2>&1 | tee "$E/D_dlq.log"
log "D done"
log done; touch "$E/.done"
