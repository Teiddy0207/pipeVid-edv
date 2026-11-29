#!/usr/bin/env bash
# Timeline of one upload, split into the milestones GVHD asked for (22/11 §4.1):
#   confirm sent → confirm answered → job published (DB job_published_at)
#   → worker received (log) → FFmpeg start (log) → FFmpeg done / COMPLETED sent (log)
#   → webhook applied (DB transcode_completed_at) → client sees status=complete.
# Every step is joined by the job ID (videos.current_job_id) and video ID.
# The "first frame playable" milestone is measured by a browser (abr_check.js).
#
#   API=http://127.0.0.1:8080 DB_CONTAINER=pipevid-db-1 \
#   bash bench/scripts/upload_timeline.sh <clip.mp4> <runs> <out-dir>
# Creates one account timeline_<ts>@bench.test (removed by cleanup_bench_data.sh).
set -uo pipefail
source "$(dirname "$0")/lib.sh"
CLIP="$1"; RUNS="${2:-3}"; OUT="$3"; mkdir -p "$OUT"
WORKER="${WORKER_CONTAINER:-pipevid-transcode-worker-1}"
ms() { date +%s%3N; }
iso() { date -u -d "@$(echo "$1" | sed 's/...$/.&/')" +%H:%M:%S.%3N; }

EMAIL="timeline_$RUN_ID@bench.test"
json_post "$V1/auth/register" "{\"username\":\"timeline_$RUN_ID\",\"email\":\"$EMAIL\",\"password\":\"password123\"}" >/dev/null
TOKEN=$(json_post "$V1/auth/login" "{\"email\":\"$EMAIL\",\"password\":\"password123\"}" | jq -r .token)
echo "== Upload timeline, clip $(basename "$CLIP"), $RUNS run(s), account $EMAIL — $(date -Is) =="
echo "run,video_id,job_id,confirm_ms,publish_ms,queue_wait_ms,ffmpeg_ms,webhook_ms,total_ms" >"$OUT/timeline.csv"

for r in $(seq 1 "$RUNS"); do
	read -r VID _ < <(upload_video "$TOKEN" "$CLIP" "Video thử chất lượng 120 giây (lần $r)")
	t_send=$(ms)
	code=$(confirm_upload "$TOKEN" "$VID")
	t_ack=$(ms)
	st=$(wait_status "$TOKEN" "$VID" 900)
	t_seen=$(ms)
	JOB=$(current_job "$VID")
	pub=$(sql "SELECT (extract(epoch from job_published_at)*1000)::bigint FROM videos WHERE id='$VID'")
	done_db=$(sql "SELECT (extract(epoch from transcode_completed_at)*1000)::bigint FROM videos WHERE id='$VID'")
	logs=$(docker logs --since 20m "$WORKER" 2>&1 | grep "$JOB")
	lt() { grep "$1" <<<"$logs" | head -1 | awk '{print $1}' | xargs -I{} date -d {} +%s%3N; }
	recv=$(lt 'Received transcode job'); ff=$(lt 'Starting FFmpeg'); fin=$(lt 'Transcode job completed')
	echo
	echo "-- run $r: video $VID, job $JOB, confirm HTTP $code, final status $st"
	printf '   %-44s %s  (+%6d ms)\n' \
		"1. client gửi confirm-upload" "$(iso $t_send)" 0 \
		"2. API trả lời confirm-upload" "$(iso $t_ack)" $((t_ack - t_send)) \
		"3. job publish lên NATS (job_published_at)" "$(iso $pub)" $((pub - t_send)) \
		"4. worker nhận job (log)" "$(iso $recv)" $((recv - t_send)) \
		"5. FFmpeg bắt đầu (log)" "$(iso $ff)" $((ff - t_send)) \
		"6. FFmpeg xong, gửi COMPLETED (log)" "$(iso $fin)" $((fin - t_send)) \
		"7. backend áp dụng webhook (completed_at)" "$(iso $done_db)" $((done_db - t_send)) \
		"8. client thấy status=complete (poll 1 s)" "$(iso $t_seen)" $((t_seen - t_send))
	echo "$r,$VID,$JOB,$((t_ack - t_send)),$((pub - t_send)),$((ff - pub)),$((fin - ff)),$((done_db - fin)),$((done_db - t_send))" >>"$OUT/timeline.csv"
	echo "$VID" >>"$OUT/video_ids.txt"
done
echo
echo "(đồng hồ: mọi mốc lấy trên cùng một máy — client curl, PostgreSQL và log worker đều chạy trên VPS)"
cat "$OUT/timeline.csv"
