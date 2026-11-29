#!/usr/bin/env bash
# Live chat + hearts (Redis Stream → live-agg → PostgreSQL) on the deployed stack.
# A separate bench backend (same image and env as prod, RATE_LIMIT_ENABLED=false,
# 127.0.0.1:18082 only) takes the load, so the public site keeps its rate limits.
# The prod SRS and the prod live-agg worker are used as-is. Node and ffmpeg run in
# a throwaway node container (ffmpeg = the static binary from the worker image).
#
#   bash bench/scripts/run_live_events_docker.sh [chats=1000] [hearts=10000] [users=10] [reps=3]
set -uo pipefail
cd /opt/pipevid
CHATS=${1:-1000} HEARTS=${2:-10000} USERS=${3:-10} REPS=${4:-3}
E="${OUTDIR:-/opt/pipevid/evidence/live-events-$(date +%Y%m%d)}"; mkdir -p "$E"
APP_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-app-1)
AGG_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-live-agg-1)
ENVF=$(mktemp); chmod 600 "$ENVF"
docker inspect pipevid-app-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$ENVF"
FF=/opt/pipevid/bench/ffmpeg-static
[[ -x "$FF" ]] || docker cp pipevid-transcode-worker-1:/usr/local/bin/ffmpeg "$FF"
log() { echo "[$(date '+%F %T')] $*" | tee -a "$E/run.log"; }
trap 'docker rm -f bench-live >/dev/null 2>&1; rm -f "$ENVF"; kill $SAMPLER 2>/dev/null' EXIT

{
	echo "# live events run — $(date -Is) on $(hostname)"
	lscpu | grep -E 'Model name|^CPU\(s\)'; free -h | head -2
	echo "app image: $APP_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$APP_IMG")"
	echo "live-agg image: $AGG_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$AGG_IMG")"
	echo "live-agg replicas: $(docker ps --filter name=live-agg -q | wc -l)"
	echo "load: chats=$CHATS hearts=$HEARTS users=$USERS concurrency=20 reps=$REPS; load generator on the same VPS"
} >"$E/00_setup.txt" 2>&1

docker rm -f bench-live >/dev/null 2>&1
docker run -d --name bench-live --network pipevid_default -p 127.0.0.1:18082:8080 --env-file "$ENVF" \
	-e RATE_LIMIT_ENABLED=false "$APP_IMG" >/dev/null
for _ in $(seq 1 60); do curl -sf -o /dev/null http://127.0.0.1:18082/healthz && break; sleep 1; done
log "bench-live up ($APP_IMG)"

( while :; do ts=$(date +%s.%N); docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' | sed "s|^|$ts,|"; done >>"$E/docker_stats.csv" ) &
SAMPLER=$!

for rep in $(seq 1 "$REPS"); do
	log "rep $rep"
	docker run --rm --network host -e API=http://127.0.0.1:18082 -e RTMP=rtmp://127.0.0.1:1935/live -e CONCURRENCY=20 \
		-v /opt/pipevid/bench/scripts:/s:ro -v "$FF":/usr/local/bin/ffmpeg:ro node:22-alpine \
		node /s/live_events_check.mjs "$CHATS" "$HEARTS" "$USERS" >"$E/rep$rep.log" 2>&1
	log "  exit $? — $(tail -1 "$E/rep$rep.log")"
	tail -1 "$E/rep$rep.log" | grep '^{' | sed "s/^{/{\"rep\":$rep,/" >>"$E/live_events.jsonl"
	sleep 45 # let the stream end and the session close before the next rep
done
log done; touch "$E/.done"
