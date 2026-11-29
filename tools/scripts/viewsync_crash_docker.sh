#!/usr/bin/env bash
# F5/F6 — view-sync crashes at the two boundaries of a flush (GVHD 22/11 §3.4.3):
#   F5 before_commit : the Postgres transaction is rolled back
#   F6 after_commit  : committed, but the in-flight batch is still in Redis
# plus views that arrive while a batch is stuck in flight.
#
# Reference counts are seeded straight into the Redis counter the backend
# increments on every accepted view (video_views:<id>), so the expected total
# is known independently of the counter under test. At every step the script
# prints: DB videos.views, Redis counter, in-flight hash, and the total the API
# shows to users (DB + counter + in-flight, view repo GetPendingViewsForVideo).
#
# The prod view-sync container is stopped during the test so that only the
# one-shot containers (same image, VIEW_SYNC_ONCE=true [+ VIEW_SYNC_FAULT]) run.
#
#   API=https://pipevid.quanh.top DB_CONTAINER=pipevid-db-1 REDIS_CONTAINER=pipevid-redis-1 \
#   VIEWSYNC_CONTAINER=pipevid-view-sync-1 VIDEO_ID=<public complete video> \
#   bash bench/scripts/viewsync_crash_docker.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

REDIS_CONTAINER="${REDIS_CONTAINER:-pipevid-redis-1}"
VS="${VIEWSYNC_CONTAINER:-pipevid-view-sync-1}"
VID="${VIDEO_ID:?VIDEO_ID required}"
IMAGE=$(docker inspect -f '{{.Config.Image}}' "$VS")
NET=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "$VS")
ENVF="$WORK/vs.env.$RUN_ID"
docker inspect "$VS" --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$ENVF"; chmod 600 "$ENVF"

rc() { docker exec "$REDIS_CONTAINER" redis-cli "$@"; }
dbv() { sql "SELECT views FROM videos WHERE id='$VID'"; }
ctr() { local v; v=$(rc GET "video_views:$VID"); echo "${v:-0}"; }
inf() { local v; v=$(rc HGET view_sync:inflight "$VID"); echo "${v:-0}"; }
api() { curl -s "$V1/videos/$VID" | jq -r '.views // .data.views'; }
state() { echo "   [$(date +%T.%3N)] $1: DB=$(dbv) counter=$(ctr) inflight=$(inf) batch=$(rc GET view_sync:inflight_batch | cut -c1-8) API=$(api)"; }
once() { # once [fault] -> exit code of a one-shot view-sync run
	docker run --rm --network "$NET" --env-file "$ENVF" -e VIEW_SYNC_ONCE=true ${1:+-e VIEW_SYNC_FAULT=$1} "$IMAGE" >"$WORK/vs.$RUN_ID.log" 2>&1
	local c=$?
	sed 's/^/      vs| /' "$WORK/vs.$RUN_ID.log" | cut -c1-220
	return $c
}

echo "== F5/F6 view-sync crash windows on video $VID ($IMAGE, run $RUN_ID) — $(date -Is) =="
note() { echo "   [$(date +%T.%3N)] $*"; }
note "docker stop $VS (only one-shot runs from now on)"; docker stop "$VS" >/dev/null
once; state "baseline after a clean flush"
B0=$(dbv)
check "baseline: nothing pending" "0 0" "$(ctr) $(inf)"

echo "-- F5: crash BEFORE commit"
rc INCRBY "video_views:$VID" 100 >/dev/null; state "seeded 100 views (reference +100)"
once before_commit; check "F5 one-shot exited at the fault (code 3)" 3 "$?"
state "after crash before commit"
check "F5 DB unchanged (transaction rolled back)" "$B0" "$(dbv)"
check "F5 the 100 views wait in the in-flight batch" 100 "$(inf)"
check "F5 API total neither lost nor doubled" "$((B0 + 100))" "$(api)"
rc INCRBY "video_views:$VID" 7 >/dev/null; state "7 more views arrive while the batch is stuck (reference +107)"
check "F5 API total includes them" "$((B0 + 107))" "$(api)"
once; check "F5 next clean run exits 0" 0 "$?"
state "after recovery run"
check "F5 DB = baseline + 107 (leftover batch + new views, each once)" "$((B0 + 107))" "$(dbv)"
check "F5 Redis clean" "0 0" "$(ctr) $(inf)"
B1=$(dbv)

echo "-- F6: crash AFTER commit, before the in-flight batch is released"
rc INCRBY "video_views:$VID" 50 >/dev/null; state "seeded 50 views (reference +50)"
once after_commit; check "F6 one-shot exited at the fault (code 3)" 3 "$?"
state "after crash after commit"
check "F6 DB already has the 50 (committed)" "$((B1 + 50))" "$(dbv)"
check "F6 batch still in Redis" 50 "$(inf)"
F6API=$(api)
note "API total while the committed batch is still in flight: $F6API (reference $((B1 + 50)); difference $((F6API - B1 - 50)))"
check "F6 API total during the window equals the reference" "$((B1 + 50))" "$F6API"
rc INCRBY "video_views:$VID" 3 >/dev/null; state "3 more views arrive (reference +53)"
once; check "F6 next clean run exits 0" 0 "$?"
grep -q "already applied before a crash" "$WORK/vs.$RUN_ID.log" && note "recovery run logged: batch already applied before a crash, skipping"
state "after recovery run"
check "F6 DB = B1 + 53 (the committed batch was NOT applied twice)" "$((B1 + 53))" "$(dbv)"
check "F6 Redis clean" "0 0" "$(ctr) $(inf)"
check "F6 API total equals the reference" "$((B1 + 53))" "$(api)"

note "docker start $VS"; docker start "$VS" >/dev/null
rm -f "$ENVF"
finish
