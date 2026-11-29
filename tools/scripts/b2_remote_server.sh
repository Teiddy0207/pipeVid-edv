#!/usr/bin/env bash
# Server half of B2 with a SEPARATE load generator (GVHD 28/11: "tách máy sinh tải").
# Runs on the VPS from /opt/pipevid; the client half is bench/scripts/run_b2_remote.sh.
#   b2_remote_server.sh setup <allowed-ip> <outdir>   start bench-q (Redis) on a public port, seed 50 videos + 700 viewers
#   b2_remote_server.sh mode  <redis|direct_db>       (re)start the bench backend for that mode (18081 / 18083)
#   b2_remote_server.sh sums                           "<db_sum> <pending_sum>" for the 50 seed videos
#   b2_remote_server.sh stats-start | stats-stop       docker stats sampler → <outdir>/docker_stats.csv
#   b2_remote_server.sh teardown                       remove bench backends + firewall rules, clean bench data
# Ports are published on 0.0.0.0 but DOCKER-USER drops every source except <allowed-ip>
# (docker-published ports bypass ufw, so ufw rules would not restrict them).
set -uo pipefail
cd /opt/pipevid
export INTERNAL_WEBHOOK_SECRET=unused
source bench/scripts/lib.sh >/dev/null 2>&1
DB_CONTAINER=pipevid-db-1
ST=/opt/pipevid/evidence/.b2remote; mkdir -p "$ST"
NET=pipevid_default
APP_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-app-1)
WORKER_IMG=$(docker inspect -f '{{.Config.Image}}' pipevid-transcode-worker-1)
q() { docker exec "$DB_CONTAINER" psql -U user -d db -tAc "$1"; }
ENVF="$ST/app.env"
docker inspect pipevid-app-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -v '^$' >"$ENVF"; chmod 600 "$ENVF"

fw_on() { local ip=$1
	for p in 18081 18083; do
		iptables -C DOCKER-USER -p tcp -m conntrack --ctorigdstport $p ! --ctorigsrc "$ip" -j DROP 2>/dev/null ||
			iptables -I DOCKER-USER -p tcp -m conntrack --ctorigdstport $p ! --ctorigsrc "$ip" -j DROP
	done; echo "$ip" >"$ST/allowed_ip"; }
fw_off() { local ip; ip=$(cat "$ST/allowed_ip" 2>/dev/null) || return 0
	for p in 18081 18083; do while iptables -D DOCKER-USER -p tcp -m conntrack --ctorigdstport $p ! --ctorigsrc "$ip" -j DROP 2>/dev/null; do :; done; done; }

start_backend() { # name port [args]
	local name=$1 port=$2; shift 2
	docker rm -f bench-q bench-d >/dev/null 2>&1
	docker run -d --name "$name" --network "$NET" -p "${BIND:-0.0.0.0}:$port:8080" --env-file "$ENVF" -e RATE_LIMIT_ENABLED=false "$@" "$APP_IMG" >/dev/null
	for _ in $(seq 1 60); do [[ "$(status "http://127.0.0.1:$port/healthz")" == 200 ]] && { echo "$name up :$port"; return 0; }; sleep 1; done
	echo "$name failed"; docker logs --tail 30 "$name"; return 1; }

case "${1:-}" in
setup)
	ip=$2; out=$3; mkdir -p "$out"; echo "$out" >"$ST/outdir"
	fw_on "$ip"
	start_backend bench-q 18081 || exit 1
	{ echo "# B2 remote run — $(date -Is) on $(hostname)"; lscpu | grep -E 'Model name|^CPU\(s\)'; free -h | head -2
	  echo "app image: $APP_IMG $(docker image inspect -f '{{index .RepoDigests 0}}' "$APP_IMG")"
	  docker inspect pipevid-view-sync-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep VIEW_SYNC_INTERVAL
	  echo "load generator: separate machine $ip (k6 over the Internet), backend port published, DOCKER-USER allows only $ip"
	  echo "idle vmstat:"; vmstat 1 5; } >"$out/00_setup_server.txt" 2>&1
	V1=http://127.0.0.1:18081/v1
	curl -s -o /dev/null -X POST $V1/auth/register -H 'Content-Type: application/json' -d '{"username":"b2owner","email":"b2owner@bench.test","password":"password123"}'
	OT=$(curl -s -X POST $V1/auth/login -H 'Content-Type: application/json' -d '{"email":"b2owner@bench.test","password":"password123"}' | jq -r .token)
	[[ -s "$out/clip_2s.mp4" ]] || docker run --rm -v "$out:/out" --entrypoint /usr/local/bin/ffmpeg "$WORKER_IMG" -hide_banner -loglevel error -y \
		-f lavfi -i testsrc2=size=1920x1080:rate=30:duration=2 -f lavfi -i sine=frequency=440:duration=2 -c:v libx264 -preset veryfast -b:v 6M -c:a aac -shortest /out/clip_2s.mp4
	read -r SEED _ <<<"$(upload_video "$OT" "$out/clip_2s.mp4" "b2 seed 0")"
	confirm_upload "$OT" "$SEED" >/dev/null
	echo "seed $SEED → $(wait_status "$OT" "$SEED" 300)"
	docker exec -i "$DB_CONTAINER" psql -U user -d db -q -v ON_ERROR_STOP=1 <<SQL
CREATE TEMP TABLE t AS SELECT * FROM videos WHERE id='$SEED';
INSERT INTO videos SELECT gen_random_uuid()::text, user_id, 'b2 seed '||g, description, category, status, visibility, raw_s3_key, hls_url,
  thumbnail_url, duration, 0, now(), now(), is_reel, current_job_id, queued_at, transcode_started_at, transcode_completed_at, job_published_at
  FROM t, generate_series(1,49) g;
SQL
	curl -s -o /dev/null -X POST $V1/auth/register -H 'Content-Type: application/json' -d '{"username":"b2v_0","email":"b2v_0@bench.test","password":"password123"}'
	docker exec -i "$DB_CONTAINER" psql -U user -d db -q -v ON_ERROR_STOP=1 <<'SQL'
INSERT INTO users (id, username, email, password_hash, created_at, updated_at, is_banned, role)
SELECT gen_random_uuid(), 'b2v_'||g, 'b2v_'||g||'@bench.test', u.password_hash, now(), now(), false, u.role
  FROM users u, generate_series(1,699) g WHERE u.email='b2v_0@bench.test';
SQL
	"$0" tokens
	q "SELECT id FROM videos WHERE title LIKE 'b2 seed %' ORDER BY title" | jq -R . | jq -s . >"$ST/b2_videos.json"
	echo "viewers=$(jq 'map(select(length>20))|length' "$ST/b2_tokens.json") videos=$(jq length "$ST/b2_videos.json")"
	;;
fw)
	fw_on "$2"; echo "$3" >"$ST/outdir"; mkdir -p "$3" ;;
tokens)
	LP=18081; docker ps --format '{{.Names}}' | grep -qx bench-d && LP=18083
	q "SELECT email FROM users WHERE email LIKE 'b2v\_%@bench.test' ORDER BY (substring(email from 5 for position('@' in email)-5))::int" |
		LP=$LP xargs -P 16 -I{} sh -c 'printf "%s %s\n" "{}" "$(curl -s -X POST http://127.0.0.1:$LP/v1/auth/login -H "Content-Type: application/json" -d "{\"email\":\"{}\",\"password\":\"password123\"}" | jq -r .token)"' |
		sort -t_ -k2 -n | awk '{print $2}' | jq -R . | jq -s . >"$ST/b2_tokens.json"
	echo "tokens refreshed: $(jq 'map(select(length>20))|length' "$ST/b2_tokens.json")" ;;
mode)
	if [[ $2 == direct_db ]]; then start_backend bench-d 18083 -e VIEW_COUNTER_MODE=direct_db; else start_backend bench-q 18081; fi ;;
sums)
	VIDS="'$(jq -r 'join("'"','"'")' "$ST/b2_videos.json")'"
	db=$(q "SELECT COALESCE(SUM(views),0) FROM videos WHERE id IN ($VIDS)")
	pend=$({ docker exec pipevid-redis-1 redis-cli MGET $(jq -r '.[] | "video_views:" + .' "$ST/b2_videos.json")
	         docker exec pipevid-redis-1 redis-cli HMGET view_sync:inflight $(jq -r '.[]' "$ST/b2_videos.json"); } | awk '{s+=$1} END{print s+0}')
	echo "$db $pend" ;;
stats-start)
	out=$(cat "$ST/outdir")
	nohup bash -c "while :; do ts=\$(date +%s.%N); docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' | sed \"s|^|\$ts,|\"; done >>'$out/docker_stats.csv'" >/dev/null 2>&1 &
	echo $! >"$ST/sampler.pid"; nohup vmstat -t 1 >>"$out/vmstat.txt" 2>&1 & echo $! >"$ST/vmstat.pid" ;;
stats-stop)
	kill "$(cat "$ST/sampler.pid")" "$(cat "$ST/vmstat.pid")" 2>/dev/null; pkill -f "docker stats --no-stream" 2>/dev/null; true ;;
teardown)
	"$0" stats-stop
	docker rm -f bench-q bench-d >/dev/null 2>&1
	fw_off
	BIND=127.0.0.1 start_backend bench-q 18081 >/dev/null 2>&1   # localhost-only, rate-limit-off backend for cleanup, then removed
	API=http://127.0.0.1:18081 NO_SLEEP=1 bash bench/scripts/cleanup_bench_data.sh 2>&1 | tail -5
	docker rm -f bench-q >/dev/null 2>&1
	iptables -L DOCKER-USER -n | sed -n '1,6p' ;;
*) echo "usage: $0 setup|mode|sums|stats-start|stats-stop|teardown"; exit 2 ;;
esac
