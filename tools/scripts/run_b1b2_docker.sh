#!/usr/bin/env bash
# B1 + B2 on the deployed Docker stack, per bench/KE_HOACH_DO_B1_B2.md:
#   B1 queue  : bench backend (same image as prod, rate limit off) + the prod
#               transcode worker (cpus 2.0); 1/5/20 jobs × 3 runs, 30 s clip
#   B1 confirm: confirm-upload latency series, 40 lots × 5 (N = 200), 2 s clip
#   B1 sync   : backend-sync image (same binary + same FFmpeg 7.0.2), FFmpeg in
#               the request, cpus 2.0 like the worker; 1/5/20 × 3
#   B2        : logged-in viewers, real tickets aged ≥ 11 s, Redis vs direct DB,
#               100/500/1000 req/s × 30 s × 3, plus a duplicate set per mode
# CPU/RAM per container (docker stats) are sampled for the whole run.
#
# Run on the VPS from /opt/pipevid (needs secrets.env, bench/media, pipebench, k6):
#   nohup bash bench/scripts/run_b1b2_docker.sh > bench.nohup 2>&1 &
set -uo pipefail
cd /opt/pipevid
export INTERNAL_WEBHOOK_SECRET=unused
source bench/scripts/lib.sh >/dev/null 2>&1
DB_CONTAINER=pipevid-db-1
E="${OUTDIR:-/opt/pipevid/evidence/bench-$(date +%Y%m%d)}"
mkdir -p "$E"
PB=/opt/pipevid/bench/pipebench
K6=/opt/pipevid/bench/k6bin
CLIP=/opt/pipevid/bench/media/test_1080p_30s.mp4
REPS="${REPS:-3}"
LEVELS="${LEVELS:-1 5 20}"
RATES="${RATES:-100 500 1000}"
NET=pipevid_default
APP_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-app-1)
SYNC_IMG="${SYNC_IMG:-ghcr.io/teiddy0207/pipevid-backend-sync:0.0.16}"
WORKER_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-transcode-worker-1)
ENVF="$WORK/app.env"; docker inspect pipevid-app-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$ENVF"; chmod 600 "$ENVF"
log() { echo "[$(date '+%F %T')] $*" | tee -a "$E/run.log"; }
q() { docker exec "$DB_CONTAINER" psql -U user -d db -tAc "$1"; }
make_clip2() { [[ -s "$E/clip_2s.mp4" ]] && return 0 # 2 s 1080p clip: confirm series + B2 seed video
	docker run --rm -v "$E:/out" --entrypoint /usr/local/bin/ffmpeg "$WORKER_IMG" -hide_banner -loglevel error -y \
		-f lavfi -i testsrc2=size=1920x1080:rate=30:duration=2 -f lavfi -i sine=frequency=440:duration=2 \
		-c:v libx264 -preset veryfast -b:v 6M -c:a aac -shortest /out/clip_2s.mp4; }
plan() { for rep in $(seq 1 "$REPS"); do for n in $LEVELS; do echo "$rep:$n"; done; done; } # default B1 runs, "rep:n"
# Re-runs of single configurations (all optional; unset = the full plan):
#   B1Q_RUNS="1:5" B1S_RUNS="2:20" SKIP_CONFIRM=1 KIND_SUFFIX=-rerun
#   B2_RUNS="direct_db:3:500:5:10" TAG_SUFFIX=_rerun OUTDIR=/opt/pipevid/evidence/bench-rerun-…

start_backend() { # start_backend <name> <port> <image> [docker run args…]
	local name=$1 port=$2 img=$3; shift 3
	docker rm -f "$name" >/dev/null 2>&1
	docker run -d --name "$name" --network "$NET" -p "127.0.0.1:$port:8080" --env-file "$ENVF" \
		-e RATE_LIMIT_ENABLED=false "$@" "$img" >/dev/null
	for _ in $(seq 1 60); do [[ "$(status "http://127.0.0.1:$port/healthz")" == 200 ]] && { log "$name up on :$port ($img)"; return 0; }; sleep 1; done
	log "$name did not start"; docker logs --tail 30 "$name" >>"$E/run.log" 2>&1; return 1
}
stop_backend() { docker rm -f "$1" >/dev/null 2>&1; log "$1 removed"; }

# ------------------------------------------------------------------ record the setup
{
	echo "# B1/B2 run — $(date -Is) on $(hostname)"
	lscpu | grep -E 'Model name|^CPU\(s\)'; free -h | head -2; uname -r
	echo "app image: $APP_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$APP_IMG")"
	echo "sync image: $SYNC_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$SYNC_IMG" 2>/dev/null)"
	echo "worker image: $WORKER_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$WORKER_IMG")"
	echo "worker limits: NanoCpus=$(docker inspect -f '{{.HostConfig.NanoCpus}}' pipevid-transcode-worker-1) CpuShares=$(docker inspect -f '{{.HostConfig.CpuShares}}' pipevid-transcode-worker-1)"
	echo "view-sync interval: $(docker inspect pipevid-view-sync-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep VIEW_SYNC_INTERVAL)"
	echo "k6: $($K6 version | head -1)"; echo "clip: $(sha256sum "$CLIP")"
	echo "load generator: same VPS (no separate machine)"
	echo "idle vmstat:"; vmstat 1 5
} >"$E/00_setup.txt" 2>&1

# ------------------------------------------------------------------ docker stats sampler
( while :; do ts=$(date +%s.%N); docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' | sed "s|^|$ts,|"; done >>"$E/docker_stats.csv" ) &
SAMPLER=$!
trap 'kill $SAMPLER 2>/dev/null; docker rm -f bench-q bench-s bench-d >/dev/null 2>&1' EXIT

# ------------------------------------------------------------------ B1 queue
start_backend bench-q 18081 "$APP_IMG" || exit 1
if [[ "${SKIP_B1:-}" != 1 ]]; then
	for rn in ${B1Q_RUNS:-$(plan)}; do rep=${rn%%:*} n=${rn##*:}
		log "B1 queue rep=$rep n=$n"
		"$PB" transcode -api http://127.0.0.1:18081 -n "$n" -file "$CLIP" -label queue -kind "B1-rep$rep${KIND_SUFFIX:-}" \
			-db-container "$DB_CONTAINER" -procs ffmpeg,transcode-worke,app -idle 5s >>"$E/b1_queue.jsonl" 2>>"$E/b1_queue.stderr" || log "  run failed"
		sleep 20
	done

	if [[ "${SKIP_CONFIRM:-}" != 1 ]]; then
	log "B1 confirm series (40 × 5, 2 s clip)"
	make_clip2
	for i in $(seq 1 "${CONFIRM_LOTS:-40}"); do
		"$PB" transcode -api http://127.0.0.1:18081 -n 5 -file "$E/clip_2s.mp4" -label queue-confirm -kind "B1-confirm-$i" \
			-db-container "$DB_CONTAINER" -procs ffmpeg -idle 1s >>"$E/b1_confirm_series.jsonl" 2>>"$E/b1_confirm.stderr" || log "  lot $i failed"
	done
	fi

	start_backend bench-s 18082 "$SYNC_IMG" -e TRANSCODE_MODE=sync --cpus 2.0 --cpu-shares 512 || exit 1
	for rn in ${B1S_RUNS:-$(plan)}; do rep=${rn%%:*} n=${rn##*:}
		log "B1 sync rep=$rep n=$n"
		"$PB" transcode -api http://127.0.0.1:18082 -n "$n" -file "$CLIP" -label sync -workers 0 -kind "B1-rep$rep${KIND_SUFFIX:-}" \
			-db-container "$DB_CONTAINER" -procs ffmpeg,app -idle 5s >>"$E/b1_sync.jsonl" 2>>"$E/b1_sync.stderr" || log "  run failed"
		sleep 20
	done
	stop_backend bench-s

	log "export per-job timeline (B1)"
	q "COPY (SELECT v.id, v.title, v.status, v.created_at, v.queued_at, v.job_published_at, v.transcode_started_at, v.transcode_completed_at
	        FROM videos v WHERE v.title LIKE 'bench %' ORDER BY v.created_at) TO STDOUT WITH CSV HEADER" >"$E/b1_jobs_timeline.csv"
	docker logs --since 6h pipevid-transcode-worker-1 2>&1 | grep -E "Received transcode job|Starting FFmpeg|Transcode job completed" >"$E/b1_worker_log.txt"
fi

# ------------------------------------------------------------------ B2 setup
if [[ "${SKIP_B2:-}" != 1 ]]; then
	log "B2 setup: 1 transcoded video cloned to 50 rows, 700 logged-in viewers"
	OT=$(curl -s -X POST http://127.0.0.1:18081/v1/auth/register -H 'Content-Type: application/json' -d '{"username":"b2owner","email":"b2owner@bench.test","password":"password123"}' >/dev/null;
		curl -s -X POST http://127.0.0.1:18081/v1/auth/login -H 'Content-Type: application/json' -d '{"email":"b2owner@bench.test","password":"password123"}' | jq -r .token)
	V1=http://127.0.0.1:18081/v1
	make_clip2
	read -r SEED _ <<<"$(upload_video "$OT" "$E/clip_2s.mp4" "b2 seed 0")"
	confirm_upload "$OT" "$SEED" >/dev/null
	log "  seed video $SEED → $(wait_status "$OT" "$SEED" 300)"
	docker exec -i "$DB_CONTAINER" psql -U user -d db -q -v ON_ERROR_STOP=1 <<SQL
CREATE TEMP TABLE t AS SELECT * FROM videos WHERE id='$SEED';
INSERT INTO videos SELECT gen_random_uuid()::text, user_id, 'b2 seed '||g, description, category, status, visibility, raw_s3_key, hls_url,
  thumbnail_url, duration, 0, now(), now(), is_reel, current_job_id, queued_at, transcode_started_at, transcode_completed_at, job_published_at
  FROM t, generate_series(1,49) g;
SQL
	curl -s -o /dev/null -X POST http://127.0.0.1:18081/v1/auth/register -H 'Content-Type: application/json' -d '{"username":"b2v_0","email":"b2v_0@bench.test","password":"password123"}'
	docker exec -i "$DB_CONTAINER" psql -U user -d db -q -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO users (id, username, email, password_hash, created_at, updated_at, is_banned, role)
SELECT gen_random_uuid(), 'b2v_'||g, 'b2v_'||g||'@bench.test', u.password_hash, now(), now(), false, u.role
  FROM users u, generate_series(1,699) g WHERE u.email='b2v_0@bench.test';
SQL
	q "SELECT email FROM users WHERE email LIKE 'b2v\_%@bench.test' ORDER BY (substring(email from 5 for position('@' in email)-5))::int" |
		xargs -P 16 -I{} sh -c 'printf "%s %s\n" "{}" "$(curl -s -X POST http://127.0.0.1:18081/v1/auth/login -H "Content-Type: application/json" -d "{\"email\":\"{}\",\"password\":\"password123\"}" | jq -r .token)"' |
		sort -t_ -k2 -n | awk '{print $2}' | jq -R . | jq -s . >"$WORK/b2_tokens.json"
	q "SELECT id FROM videos WHERE title LIKE 'b2 seed %' ORDER BY title" | jq -R . | jq -s . >"$WORK/b2_videos.json"
	log "  viewers=$(jq 'map(select(length>20))|length' "$WORK/b2_tokens.json") videos=$(jq length "$WORK/b2_videos.json")"
	VIDS_SQL="'$(jq -r 'join("'"','"'")' "$WORK/b2_videos.json")'"
	db_sum() { q "SELECT COALESCE(SUM(views),0) FROM videos WHERE id IN ($VIDS_SQL)"; }
	pending_sum() { # Redis counters + claimed in-flight batch, all 50 videos, one call each
		{ docker exec pipevid-redis-1 redis-cli MGET $(jq -r '.[] | "video_views:" + .' "$WORK/b2_videos.json")
		  docker exec pipevid-redis-1 redis-cli HMGET view_sync:inflight $(jq -r '.[]' "$WORK/b2_videos.json"); } | awk '{s+=$1} END{print s+0}'; }
	k6rows() { sed -n 's/.*msg="R,\([^"]*\)".*/\1/p' "$1"; } # → i,pair,status,recorded
	OFFSET=0

	b2_run() { # b2_run <mode> <port> <rep> <rate> <dup> <duration_s>
		local mode=$1 port=$2 rep=$3 rate=$4 dup=$5 secs=$6 pairs ent sum db0 db1 p1 t_end lag exp rec200 rec1 deadline
		if [[ $dup == 1 ]]; then pairs=$((rate * secs + rate * secs / 20 + 50)); else pairs=$((rate * secs / dup)); fi
		ent="$WORK/b2_entries.json"
		"$PB" authtickets -api "http://127.0.0.1:$port" -tokens "$WORK/b2_tokens.json" -videos "$WORK/b2_videos.json" \
			-n "$pairs" -offset "$OFFSET" -dup "$dup" -out "$ent" 2>>"$E/b2.stderr" || { log "  tickets failed"; return; }
		OFFSET=$((OFFSET + pairs))
		sleep 11 # every ticket is ≥ 11 s old when redeemed (server minimum 10 s)
		db0=$(db_sum); p1=$(pending_sum)
		local tag="${mode}_r${rep}_${rate}_d${dup}${TAG_SUFFIX:-}"
		rm -f "$WORK/k6_$tag.log" # k6 --console-output appends; a leftover log from an earlier run would double the rows
		"$K6" run -q -e BASE_URL="http://127.0.0.1:$port" -e RATE="$rate" -e DURATION="${secs}s" -e ENTRIES="$ent" \
			-e TOKENS="$WORK/b2_tokens.json" -e OUT="$E/k6_$tag.json" --console-output "$WORK/k6_$tag.log" \
			bench/k6/views_auth.js >>"$E/b2_k6_stdout.txt" 2>&1
		t_end=$SECONDS
		k6rows "$WORK/k6_$tag.log" >"$WORK/k6_$tag.csv"
		rec200=$(awk -F, '$3==200' "$WORK/k6_$tag.csv" | wc -l); rec1=$(awk -F, '$3==200 && $4==1' "$WORK/k6_$tag.csv" | wc -l)
		# reference (from the scripted set, not from the counter under test):
		# valid set = every pair answered 200, each pair distinct; duplicate set = distinct pairs answered 200
		exp=$(awk -F, '$3==200 {print $2}' "$WORK/k6_$tag.csv" | sort -u | wc -l)
		local api_now=$(( $(db_sum) + $(pending_sum) - db0 - p1 ))
		deadline=$((SECONDS + 330)); lag=-1
		until (( $(db_sum) - db0 >= exp )) || ((SECONDS > deadline)); do sleep 2; done
		(( $(db_sum) - db0 >= exp )) && lag=$((SECONDS - t_end))
		sleep 5; db1=$(db_sum)
		local counted=$((db1 - db0)) abs rel
		abs=$((counted > exp ? counted - exp : exp - counted)); rel=$(awk -v a=$abs -v e=$exp 'BEGIN{printf "%.6f", (e>0 ? a/e : 0)}')
		jq -c --arg mode "$mode" --argjson rep "$rep" --argjson dup "$dup" --argjson pairs "$pairs" --argjson exp "$exp" \
			--argjson rec200 "$rec200" --argjson rec1 "$rec1" --argjson counted "$counted" --argjson abs "$abs" --argjson rel "$rel" \
			--argjson lag "$lag" --argjson api_now "$api_now" --arg ts "$(date -Is)" \
			'. + {mode:$mode, rep:$rep, dup:$dup, pairs:$pairs, reference:$exp, client_200:$rec200, client_recorded:$rec1,
			      shown_right_after:$api_now, counted_db_after_flush:$counted, abs_error:$abs, rel_error:$rel, db_lag_s:$lag, ts:$ts}' \
			"$E/k6_$tag.json" >>"$E/b2_${mode}.jsonl"
		gzip -c "$WORK/k6_$tag.csv" >"$E/k6_$tag.client.csv.gz"
		log "  B2 $tag: sent $(jq .requests "$E/k6_$tag.json") ref=$exp recorded=$rec1 shown_after=$api_now db=$counted lag=${lag}s p95=$(jq .latency_ms.p95 "$E/k6_$tag.json")"
	}

	if [[ -n "${B2_RUNS:-}" ]]; then # selected runs only, "mode:rep:rate:dup:secs …" (re-runs)
		for r in $B2_RUNS; do IFS=: read -r m rep rate dup secs <<<"$r"
			if [[ $m == direct_db ]]; then
				docker ps --format '{{.Names}}' | grep -qx bench-d || { stop_backend bench-q; start_backend bench-d 18083 "$APP_IMG" -e VIEW_COUNTER_MODE=direct_db || exit 1; }
				log "B2 direct_db rep=$rep rate=$rate dup=$dup"; b2_run direct_db 18083 "$rep" "$rate" "$dup" "$secs"; sleep 65
			else
				log "B2 redis rep=$rep rate=$rate dup=$dup"; b2_run redis 18081 "$rep" "$rate" "$dup" "$secs"
			fi
		done
	else
	for rep in $(seq 1 "$REPS"); do for rate in $RATES; do log "B2 redis rep=$rep rate=$rate"; b2_run redis 18081 "$rep" "$rate" 1 30; done; done
	for rep in $(seq 1 "$REPS"); do log "B2 redis duplicate set rep=$rep"; b2_run redis 18081 "$rep" 500 5 10; done

	stop_backend bench-q
	start_backend bench-d 18083 "$APP_IMG" -e VIEW_COUNTER_MODE=direct_db || exit 1
	for rep in $(seq 1 "$REPS"); do for rate in $RATES; do log "B2 direct_db rep=$rep rate=$rate"; b2_run direct_db 18083 "$rep" "$rate" 1 30; sleep 65; done; done
	for rep in $(seq 1 "$REPS"); do log "B2 direct_db duplicate set rep=$rep"; b2_run direct_db 18083 "$rep" 500 5 10; sleep 65; done
	fi
	stop_backend bench-d
	start_backend bench-q 18081 "$APP_IMG" || true
fi

# ------------------------------------------------------------------ clean up bench data (rate limit off backend)
log "cleanup bench accounts and videos"
API=http://127.0.0.1:18081 NO_SLEEP=1 bash bench/scripts/cleanup_bench_data.sh >>"$E/run.log" 2>&1
log "DONE"
touch "$E/.done"
