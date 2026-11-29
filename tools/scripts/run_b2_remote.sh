#!/usr/bin/env bash
# B2 (view counter, Redis vs direct PostgreSQL) with the load generator on a SEPARATE machine
# (GVHD 28/11/2026: "tách máy sinh tải"). Runs on the client; the server half is b2_remote_server.sh.
# Same method as run_b1b2_docker.sh (logged-in viewers, real tickets aged ≥ 11 s, 100/500/1000 req/s × 30 s × 3,
# reference count from the scripted set), but tickets and k6 traffic come from this machine over the Internet.
#
#   VPS=root@42.96.2.33 HOST=42.96.2.33 bash bench/scripts/run_b2_remote.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VPS="${VPS:-root@42.96.2.33}"; HOST="${HOST:-42.96.2.33}"
REPS="${REPS:-3}"; RATES="${RATES:-100 500 1000}"; SECS="${SECS:-30}"
E="${OUTDIR:-$ROOT/bench/results/$(date +%F)_b2_remote}"; mkdir -p "$E"
W="$E/.work"; mkdir -p "$W"
PB="$ROOT/bench/cmd/pipebench/pipebench"; K6="$ROOT/bench/k6/k6"
SRV=/opt/pipevid/bench/scripts/b2_remote_server.sh
RE="/opt/pipevid/evidence/$(basename "$E")"
log() { echo "[$(date '+%F %T')] $*" | tee -a "$E/run.log"; }
srv() { ssh -o ServerAliveInterval=30 "$VPS" "bash $SRV $*"; }

scp -q "$ROOT/bench/scripts/b2_remote_server.sh" "$VPS:$SRV"
MYIP=$(ssh "$VPS" 'echo ${SSH_CLIENT%% *}')
{ echo "# client (load generator) — $(date -Is) — public IP $MYIP"; uname -a; lscpu | grep -E 'Model name|^CPU\(s\)'; free -h | head -2
  echo "k6: $($K6 version | head -1)"; echo "RTT to $HOST:"; ping -c 10 -q "$HOST" | tail -2; } >"$E/00_setup_client.txt" 2>&1
if [[ "${SKIP_SETUP:-}" == 1 ]]; then log "reuse seeded data; refresh firewall + tokens"; srv fw "$MYIP" "$RE"; [[ "${MODES:-}" == direct_db ]] && srv mode direct_db | tee -a "$E/run.log"; srv tokens | tee -a "$E/run.log"
else log "server setup (allowed IP $MYIP)"; srv setup "$MYIP" "$RE" 2>&1 | tee -a "$E/run.log"; fi
scp -q "$VPS:/opt/pipevid/evidence/.b2remote/b2_tokens.json" "$VPS:/opt/pipevid/evidence/.b2remote/b2_videos.json" "$W/"
log "viewers=$(jq 'map(select(length>20))|length' "$W/b2_tokens.json") videos=$(jq length "$W/b2_videos.json")"
srv stats-start
trap 'srv stats-stop >/dev/null 2>&1' EXIT
OFFSET=0
k6rows() { sed -n 's/.*msg="R,\([^"]*\)".*/\1/p' "$1"; }
sums() { srv sums; }

b2_run() { # mode port rep rate
	local mode=$1 port=$2 rep=$3 rate=$4 pairs tag t_end db0 p1 db1 lag exp rec200 rec1 deadline
	pairs=$((rate * SECS + rate * SECS / 20 + 50)); tag="${mode}_r${rep}_${rate}"
	( vmstat -t 1 >"$E/client_vmstat_$tag.txt" ) & local VM=$!
	"$PB" authtickets -api "http://$HOST:$port" -tokens "$W/b2_tokens.json" -videos "$W/b2_videos.json" \
		-n "$pairs" -offset "$OFFSET" -dup 1 -c 64 -out "$W/entries.json" 2>>"$E/b2.stderr" || { log "  tickets failed"; kill $VM; return; }
	OFFSET=$((OFFSET + pairs))
	sleep 11
	read -r db0 p1 <<<"$(sums)"
	rm -f "$W/k6_$tag.log"
	"$K6" run -q -e BASE_URL="http://$HOST:$port" -e RATE="$rate" -e DURATION="${SECS}s" -e ENTRIES="$W/entries.json" \
		-e TOKENS="$W/b2_tokens.json" -e OUT="$E/k6_$tag.json" --console-output "$W/k6_$tag.log" \
		"$ROOT/bench/k6/views_auth.js" >>"$E/b2_k6_stdout.txt" 2>&1
	t_end=$SECONDS; kill $VM 2>/dev/null
	k6rows "$W/k6_$tag.log" >"$W/k6_$tag.csv"
	rec200=$(awk -F, '$3==200' "$W/k6_$tag.csv" | wc -l); rec1=$(awk -F, '$3==200 && $4==1' "$W/k6_$tag.csv" | wc -l)
	exp=$(awk -F, '$3==200 {print $2}' "$W/k6_$tag.csv" | sort -u | wc -l)
	read -r a b <<<"$(sums)"; local api_now=$((a + b - db0 - p1))
	deadline=$((SECONDS + 330)); lag=-1
	while :; do read -r a b <<<"$(sums)"; ((a - db0 >= exp)) && { lag=$((SECONDS - t_end)); break; }; ((SECONDS > deadline)) && break; sleep 3; done
	sleep 5; read -r db1 b <<<"$(sums)"
	local counted=$((db1 - db0)) abs rel
	abs=$((counted > exp ? counted - exp : exp - counted)); rel=$(awk -v a=$abs -v e=$exp 'BEGIN{printf "%.6f", (e>0 ? a/e : 0)}')
	jq -c --arg mode "$mode" --argjson rep "$rep" --argjson pairs "$pairs" --argjson exp "$exp" --argjson rec200 "$rec200" \
		--argjson rec1 "$rec1" --argjson counted "$counted" --argjson abs "$abs" --argjson rel "$rel" --argjson lag "$lag" \
		--argjson api_now "$api_now" --arg ts "$(date -Is)" --arg gen "separate machine $MYIP" \
		'. + {mode:$mode, rep:$rep, dup:1, pairs:$pairs, reference:$exp, client_200:$rec200, client_recorded:$rec1,
		      shown_right_after:$api_now, counted_db_after_flush:$counted, abs_error:$abs, rel_error:$rel, db_lag_s:$lag,
		      load_generator:$gen, ts:$ts}' "$E/k6_$tag.json" >>"$E/b2_${mode}.jsonl"
	gzip -c "$W/k6_$tag.csv" >"$E/k6_$tag.client.csv.gz"
	log "  $tag: sent $(jq .requests "$E/k6_$tag.json") achieved $(jq '.achieved_rps // .rps // empty' "$E/k6_$tag.json") ref=$exp recorded=$rec1 db=$counted err=$abs lag=${lag}s p95=$(jq .latency_ms.p95 "$E/k6_$tag.json") dropped=$(jq '.dropped_iterations // empty' "$E/k6_$tag.json")"
}

if [[ " ${MODES:-redis direct_db} " == *" redis "* ]]; then
for rep in $(seq 1 "$REPS"); do for rate in $RATES; do log "B2 redis rep=$rep rate=$rate"; b2_run redis 18081 "$rep" "$rate"; done; done
fi
if [[ " ${MODES:-redis direct_db} " == *" direct_db "* ]]; then
log "switch to direct_db"; srv mode direct_db | tee -a "$E/run.log"
srv tokens | tee -a "$E/run.log"; scp -q "$VPS:/opt/pipevid/evidence/.b2remote/b2_tokens.json" "$W/"   # JWT lives 1 h
for rep in $(seq 1 "$REPS"); do for rate in $RATES; do log "B2 direct_db rep=$rep rate=$rate"; b2_run direct_db 18083 "$rep" "$rate"; sleep 65; done; done
fi
srv stats-stop
log "copy server-side samples"
scp -q "$VPS:$RE/*" "$E/" 2>/dev/null
[[ "${KEEP:-}" == 1 ]] || { log "teardown (firewall rules, bench backends, bench data)"; srv teardown 2>&1 | tee -a "$E/run.log"; }
log "DONE"; touch "$E/.done"
