#!/usr/bin/env bash
# Shared helpers for the bench/ scripts. Source it; don't run it.
#
# Requires: curl, jq, openssl, ffmpeg, docker (for SQL checks in the `db`
# compose container), and backend/.env for INTERNAL_WEBHOOK_SECRET.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
API="${API:-http://localhost:8080}"
V1="$API/v1"
MINIO="${MINIO:-http://localhost:9000}"
DB_CONTAINER="${DB_CONTAINER:-db}"
ENV_FILE="${ENV_FILE:-$ROOT/backend/.env}"
SECRET="${INTERNAL_WEBHOOK_SECRET:-$(grep -E '^INTERNAL_WEBHOOK_SECRET=' "$ENV_FILE" | cut -d= -f2-)}"
RUN_ID="${RUN_ID:-$(date +%s)$RANDOM}"
WORK="${WORK:-${TMPDIR:-/tmp}/pipevid-bench}"
mkdir -p "$WORK"

PASS=0
FAIL=0
green() { printf '\033[32m%s\033[0m\n' "$*"; }
red() { printf '\033[31m%s\033[0m\n' "$*"; }

check() { # check <description> <expected> <actual>
	if [[ "$2" == "$3" ]]; then
		PASS=$((PASS + 1)); green "  PASS  $1"
	else
		FAIL=$((FAIL + 1)); red "  FAIL  $1 (expected '$2', got '$3')"
	fi
}

finish() {
	echo
	echo "== Result: $PASS passed, $FAIL failed =="
	[[ $FAIL -eq 0 ]]
}

status() { curl -s -o /dev/null -w '%{http_code}' "$@"; }

sql() { docker exec "$DB_CONTAINER" psql -U user -d db -tAc "$1"; }

json_post() { # json_post <url> <json> [token]
	local auth=()
	[[ -n "${3:-}" ]] && auth=(-H "Authorization: Bearer $3")
	curl -s -X POST "$1" -H 'Content-Type: application/json' "${auth[@]}" -d "$2"
}

register_and_login() { # register_and_login <name> -> access token
	local email="$1_$RUN_ID@bench.test"
	json_post "$V1/auth/register" "{\"username\":\"$1_$RUN_ID\",\"email\":\"$email\",\"password\":\"password123\"}" >/dev/null
	json_post "$V1/auth/login" "{\"email\":\"$email\",\"password\":\"password123\"}" | jq -r .token
}

# signed_webhook <json> <idempotency-key> — prints the response body; the
# HTTP status goes to $WEBHOOK_STATUS_FILE.
WEBHOOK_STATUS_FILE="$WORK/webhook_status.$$"
signed_webhook() {
	local body="$1" ts sig
	ts=$(date +%s)
	sig=$(printf '%s.%s' "$ts" "$body" | openssl dgst -sha256 -hmac "$SECRET" | awk '{print $2}')
	curl -s -o - -w '\n%{http_code}' -X POST "$API/internal/webhooks/transcode" \
		-H 'Content-Type: application/json' -H "Idempotency-Key: $2" \
		-H "X-Timestamp: $ts" -H "X-Signature: $sig" -d "$body" |
		{ read -r resp; read -r code; echo "$code" >"$WEBHOOK_STATUS_FILE"; echo "$resp"; }
}

webhook_body() { # webhook_body <job_id> <video_id> <STATUS> [hls_url]
	printf '{"schema_version":1,"job_id":"%s","video_id":"%s","status":"%s","hls_master_url":"%s"}' "$1" "$2" "$3" "${4:-}"
}

# sample_video [path] — a 1080p clip ≤ 2 min. Uses $VIDEO if set, otherwise
# generates a 20 s test pattern (encodes faster than real footage).
sample_video() {
	if [[ -n "${VIDEO:-}" ]]; then
		echo "$VIDEO"
		return
	fi
	local out="$WORK/sample_1080p_20s.mp4"
	if [[ ! -s "$out" ]]; then
		ffmpeg -hide_banner -loglevel error -y \
			-f lavfi -i "testsrc2=size=1920x1080:rate=30:duration=20" \
			-f lavfi -i "sine=frequency=440:duration=20" \
			-c:v libx264 -preset veryfast -b:v 6M -c:a aac -shortest "$out"
	fi
	echo "$out"
}

# upload_video <token> <file> <title> -> "video_id raw_key"; uploads the file
# exactly like the frontend does (PUT to the returned MinIO URL).
upload_video() {
	local res vid url code
	res=$(json_post "$V1/studio/upload-url" "{\"title\":\"$3\",\"file_name\":\"clip.mp4\",\"visibility\":\"public\"}" "$1")
	vid=$(jq -r .video_id <<<"$res")
	url=$(jq -r .upload_url <<<"$res")
	code=$(status -X PUT "$url" -H 'Content-Type: video/mp4' --data-binary "@$2")
	if [[ "$code" != "200" ]]; then
		red "  upload to $url failed with HTTP $code" >&2
	fi
	echo "$vid $(jq -r .raw_s3_key <<<"$res")"
}

confirm_upload() { # confirm_upload <token> <video_id> -> HTTP status
	status -X POST "$V1/studio/confirm-upload" -H "Authorization: Bearer $1" -H 'Content-Type: application/json' -d "{\"video_id\":\"$2\"}"
}

# wait_status <token> <video_id> <timeout_s> -> final status (complete/failed/timeout)
wait_status() {
	local deadline=$((SECONDS + $3)) st
	while ((SECONDS < deadline)); do
		st=$(curl -s "$V1/videos/$2" -H "Authorization: Bearer $1" | jq -r .status)
		if [[ "$st" == "complete" || "$st" == "failed" ]]; then
			echo "$st"
			return
		fi
		sleep 1
	done
	echo timeout
}

current_job() { sql "SELECT current_job_id FROM videos WHERE id='$1'"; }
