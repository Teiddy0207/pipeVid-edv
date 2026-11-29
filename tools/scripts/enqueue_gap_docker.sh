#!/usr/bin/env bash
# F4 — the API ↔ NATS gap (GVHD 22/11 §3.4.1). MarkQueued (Postgres) and the
# JetStream publish are not one transaction, so the API can die:
#   A  after_mark_queued : video marked processing, job never published
#   B  after_publish     : job published, the client never gets the answer
# A second backend container (same image and env as prod, own port, plus
# TRANSCODE_ENQUEUE_FAULT=<point>) takes the confirm and exits at that point;
# the client then retries against the normal backend, and the prod worker
# and the backend's reconcile loop (republish unpublished jobs with the same
# job_id) have to finish the job exactly once.
#
#   API=http://127.0.0.1:8080 DB_CONTAINER=pipevid-db-1 APP_CONTAINER=pipevid-app-1 \
#   WORKER_CONTAINER=pipevid-transcode-worker-1 VIDEO=bench/media/test_1080p_30s.mp4 \
#   bash bench/scripts/enqueue_gap_docker.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

APP="${APP_CONTAINER:-pipevid-app-1}"
WORKER_CONTAINER="${WORKER_CONTAINER:-pipevid-transcode-worker-1}"
IMAGE=$(docker inspect -f '{{.Config.Image}}' "$APP")
NET=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "$APP")
ENVF="$WORK/f4.env.$RUN_ID"
docker inspect "$APP" --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$ENVF"; chmod 600 "$ENVF"
FPORT=18080
note() { echo "   [$(date +%T.%3N)] $*"; }
row() { sql "SELECT status||' job='||COALESCE(current_job_id,'-')||' published_at='||COALESCE(to_char(job_published_at,'HH24:MI:SS.MS'),'NULL')||' started='||COALESCE(to_char(transcode_started_at,'HH24:MI:SS'),'-') FROM videos WHERE id='$1'"; }
keys() { sql "SELECT COALESCE(string_agg(status||':'||outcome, ',' ORDER BY status),'-') FROM processed_webhooks WHERE job_id='$1'"; }
received() { docker logs --since "$2" "$WORKER_CONTAINER" 2>&1 | grep -c "Received transcode job.*\"jobID\": \"$1\""; }

fault_app() { # fault_app <point>: start a faulty backend on 127.0.0.1:$FPORT
	docker rm -f "f4-app-$RUN_ID" >/dev/null 2>&1
	docker run -d --name "f4-app-$RUN_ID" --network "$NET" -p "127.0.0.1:$FPORT:8080" --env-file "$ENVF" \
		-e TRANSCODE_ENQUEUE_FAULT="$1" "$IMAGE" >/dev/null
	for _ in $(seq 1 60); do [[ "$(status "http://127.0.0.1:$FPORT/healthz")" == 200 ]] && return 0; sleep 0.5; done
	return 1
}

echo "== F4 API↔NATS gap ($IMAGE, run $RUN_ID) — $(date -Is) =="
TOKEN=$(register_and_login enqgap)

echo "-- A: API dies after MarkQueued, before the publish"
read -r VA _ <<<"$(upload_video "$TOKEN" "$(sample_video)" "F4-A $RUN_ID")"
SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
fault_app after_mark_queued || { red "faulty app did not start"; exit 2; }
T0=$SECONDS
C=$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$FPORT/v1/studio/confirm-upload" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d "{\"video_id\":\"$VA\"}")
note "confirm on the faulty API → HTTP $C (000 = connection dropped); exit code $(docker wait "f4-app-$RUN_ID")"
note "$(docker logs "f4-app-$RUN_ID" 2>&1 | grep TRANSCODE_ENQUEUE_FAULT)"
JA=$(current_job "$VA"); note "DB: $(row "$VA")"
check "A video left processing with a job that was never published" "NULL" "$(sql "SELECT COALESCE(job_published_at::text,'NULL') FROM videos WHERE id='$VA'")"
check "A client retry on the normal API → 200" 200 "$(confirm_upload "$TOKEN" "$VA")"
check "A the retry does not create a second job" "$JA" "$(current_job "$VA")"
note "waiting for the backend reconcile loop (scan 15 s, age 30 s)…"
FINAL=$(wait_status "$TOKEN" "$VA" 300)
note "video A → $FINAL after $((SECONDS - T0)) s; DB: $(row "$VA")"
docker logs --since "$SINCE" "$APP" 2>&1 | grep -i "republished" | cut -c1-220 | sed 's/^/      app| /'
check "A the job was republished and the video completes" complete "$FINAL"
check "A one job id, its two webhooks applied once" "COMPLETED:applied,PROCESSING:applied" "$(keys "$JA")"
check "A the worker received the job exactly once" 1 "$(received "$JA" "$SINCE")"

echo "-- B: API dies after the publish, before answering"
read -r VB _ <<<"$(upload_video "$TOKEN" "$(sample_video)" "F4-B $RUN_ID")"
SINCE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
fault_app after_publish || { red "faulty app did not start"; exit 2; }
C=$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$FPORT/v1/studio/confirm-upload" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d "{\"video_id\":\"$VB\"}")
note "confirm on the faulty API → HTTP $C; exit code $(docker wait "f4-app-$RUN_ID")"
JB=$(current_job "$VB"); note "DB: $(row "$VB")"
check "B client retry on the normal API → 200" 200 "$(confirm_upload "$TOKEN" "$VB")"
check "B the retry does not create a second job" "$JB" "$(current_job "$VB")"
FINAL=$(wait_status "$TOKEN" "$VB" 300)
sleep 50 # past the reconcile age: a republish, if any, must be deduplicated
note "video B → $FINAL; DB: $(row "$VB")"
check "B video completes" complete "$FINAL"
check "B one job id, its two webhooks applied once" "COMPLETED:applied,PROCESSING:applied" "$(keys "$JB")"
check "B the worker received the job exactly once (no duplicate publish)" 1 "$(received "$JB" "$SINCE")"

docker rm -f "f4-app-$RUN_ID" >/dev/null 2>&1; rm -f "$ENVF"
finish
