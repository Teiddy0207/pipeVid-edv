#!/usr/bin/env bash
# B4 (Bảng 3.7) on the deployed Docker stack, same method as run_b1b2_docker.sh:
# 1 / 2 / 3 transcode workers × 1 / 5 / 20 concurrent jobs × REPS runs, 30 s clip.
#   - load goes through a bench backend (same image as prod, rate limit off, :18081)
#   - workers are containers of the prod worker image and env, each limited to
#     2.0 CPUs like the prod worker; the prod worker is stopped meanwhile (the
#     bench workers share its durable consumer, so user uploads still get done)
#   - MAX_ACK_PENDING = number of workers (consumer-wide, see transcode config)
#   - CPU/RAM per container sampled with docker stats for the whole run
# Run from /opt/pipevid:  nohup bash bench/scripts/run_b4_docker.sh > b4.nohup 2>&1 &
set -uo pipefail
cd /opt/pipevid
export INTERNAL_WEBHOOK_SECRET=unused
source bench/scripts/lib.sh >/dev/null 2>&1
DB_CONTAINER=pipevid-db-1
E="${OUTDIR:-/opt/pipevid/evidence/b4-$(date +%Y%m%d)}"; mkdir -p "$E"
PB=/opt/pipevid/bench/pipebench
CLIP=/opt/pipevid/bench/media/test_1080p_30s.mp4
REPS="${REPS:-3}" LEVELS="${LEVELS:-1 5 20}" WORKERS="${WORKERS:-1 2 3}"
NET=pipevid_default
APP_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-app-1)
WORKER_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-transcode-worker-1)
APPENV=$(mktemp); WENV=$(mktemp); chmod 600 "$APPENV" "$WENV"
docker inspect pipevid-app-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$APPENV"
docker inspect pipevid-transcode-worker-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v -e '^$' -e '^MAX_ACK_PENDING=' >"$WENV"
log() { echo "[$(date '+%F %T')] $*" | tee -a "$E/run.log"; }
stop_workers() { docker rm -f $(docker ps -aq --filter name=bench-worker-) >/dev/null 2>&1; }
cleanup() { kill $SAMPLER 2>/dev/null; stop_workers; docker rm -f bench-q >/dev/null 2>&1; docker start pipevid-transcode-worker-1 >/dev/null 2>&1; rm -f "$APPENV" "$WENV"; log "cleanup: prod worker started again"; }
trap cleanup EXIT

{
	echo "# B4 run — $(date -Is) on $(hostname)"
	lscpu | grep -E 'Model name|^CPU\(s\)'; free -h | head -2; uname -r
	echo "app image: $APP_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$APP_IMG")"
	echo "worker image: $WORKER_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$WORKER_IMG")"
	echo "worker limit: --cpus 2.0 each (same as prod worker NanoCpus=$(docker inspect -f '{{.HostConfig.NanoCpus}}' pipevid-transcode-worker-1))"
	echo "renditions: $(grep '^RENDITIONS=' "$WENV")"; echo "clip: $(sha256sum "$CLIP")"
	echo "plan: workers=[$WORKERS] levels=[$LEVELS] reps=$REPS; load generator on the same VPS"
	echo "idle vmstat:"; vmstat 1 5
} >"$E/00_setup.txt" 2>&1

( while :; do ts=$(date +%s.%N); docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' | sed "s|^|$ts,|"; done >>"$E/docker_stats.csv" ) &
SAMPLER=$!

docker rm -f bench-q >/dev/null 2>&1
docker run -d --name bench-q --network "$NET" -p 127.0.0.1:18081:8080 --env-file "$APPENV" -e RATE_LIMIT_ENABLED=false "$APP_IMG" >/dev/null
for _ in $(seq 1 60); do [[ "$(status http://127.0.0.1:18081/healthz)" == 200 ]] && break; sleep 1; done
log "bench-q up ($APP_IMG)"
docker stop pipevid-transcode-worker-1 >/dev/null; log "prod worker stopped"

for rep in ${REP_LIST:-$(seq 1 "$REPS")}; do # REP_LIST="3": re-run single reps
	for w in $WORKERS; do
		stop_workers
		for i in $(seq 1 "$w"); do
			docker run -d --name "bench-worker-$i" --network "$NET" --cpus 2.0 --env-file "$WENV" -e MAX_ACK_PENDING="$w" "$WORKER_IMG" >/dev/null
		done
		sleep 8
		for n in $LEVELS; do
			log "B4 rep=$rep workers=$w n=$n"
			"$PB" transcode -api http://127.0.0.1:18081 -n "$n" -file "$CLIP" -label queue -workers "$w" -kind "B4-rep$rep" \
				-db-container "$DB_CONTAINER" -procs ffmpeg,transcode-worke,app -idle 5s >>"$E/b4_workers.jsonl" 2>>"$E/b4.stderr" || log "  run failed"
			sleep 20
		done
	done
done
stop_workers
log done; touch "$E/.done"
