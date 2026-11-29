#!/usr/bin/env bash
# Remove every account created by the bench scripts (*@bench.test, password
# password123) and everything they own, before screenshots / the committee
# opens the demo. Videos are deleted through the API as their owner, so the
# HLS output and the raw upload are removed from MinIO as well; the remaining
# rows are then deleted in SQL (most tables have no ON DELETE CASCADE).
# Takes a pg_dump first.
#
#   API=http://127.0.0.1:8080 DB_CONTAINER=pipevid-db-1 REDIS_CONTAINER=pipevid-redis-1 \
#   bash bench/scripts/cleanup_bench_data.sh
set -uo pipefail
API="${API:-http://127.0.0.1:8080}"
DB="${DB_CONTAINER:-pipevid-db-1}"
RD="${REDIS_CONTAINER:-pipevid-redis-1}"
q() { docker exec "$DB" psql -U user -d db -tAc "$1"; }

BK="/opt/pipevid/backup/db-before-bench-cleanup-$(date +%Y%m%d-%H%M%S).sql.gz"
mkdir -p "$(dirname "$BK")"
docker exec "$DB" pg_dump -U user -d db | gzip >"$BK" && echo "backup: $BK ($(du -h "$BK" | cut -f1))" || { echo "backup failed"; exit 1; }

echo "before: users=$(q "SELECT COUNT(*) FROM users") bench=$(q "SELECT COUNT(*) FROM users WHERE email LIKE '%@bench.test'") videos=$(q "SELECT COUNT(*) FROM videos")"

# 1. videos, through the API as their owner (removes media too)
for email in $(q "SELECT DISTINCT u.email FROM users u JOIN videos v ON v.user_id::text=u.id::text WHERE u.email LIKE '%@bench.test'"); do
	tok=$(curl -s -X POST "$API/v1/auth/login" -H 'Content-Type: application/json' -d "{\"email\":\"$email\",\"password\":\"password123\"}" | jq -r '.token // empty')
	if [[ -z "$tok" ]]; then echo "  login failed for $email"; sleep 7; continue; fi
	for vid in $(q "SELECT v.id FROM videos v JOIN users u ON u.id::text=v.user_id::text WHERE u.email='$email'"); do
		code=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "$API/v1/studio/videos/$vid" -H "Authorization: Bearer $tok")
		echo "  DELETE video $vid ($email) → $code"
		docker exec "$RD" redis-cli DEL "video_views:$vid" >/dev/null
	done
	[[ -n "${NO_SLEEP:-}" ]] || sleep 7 # login is rate limited to 10/min per IP (not on a rate-limit-off bench backend)
done

# 2. every remaining row that belongs to a bench user or a deleted video
docker exec -i "$DB" psql -U user -d db -v ON_ERROR_STOP=1 <<'SQL'
BEGIN;
CREATE TEMP TABLE bench_users AS SELECT id::text AS id FROM users WHERE email LIKE '%@bench.test';
DELETE FROM processed_webhooks  WHERE video_id::text NOT IN (SELECT id::text FROM videos);
DELETE FROM comment_likes       WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM comments            WHERE user_id::text IN (SELECT id FROM bench_users) OR video_id::text NOT IN (SELECT id::text FROM videos);
DELETE FROM likes               WHERE user_id::text IN (SELECT id FROM bench_users) OR video_id::text NOT IN (SELECT id::text FROM videos);
DELETE FROM saved_videos        WHERE user_id::text IN (SELECT id FROM bench_users) OR video_id::text NOT IN (SELECT id::text FROM videos);
DELETE FROM watch_history       WHERE user_id::text IN (SELECT id FROM bench_users) OR video_id::text NOT IN (SELECT id::text FROM videos);
DELETE FROM video_subtitles     WHERE video_id::text NOT IN (SELECT id::text FROM videos);
DELETE FROM user_vocabulary     WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM follows             WHERE follower_id::text IN (SELECT id FROM bench_users) OR channel_id::text IN (SELECT id FROM bench_users);
DELETE FROM notifications       WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM post_likes          WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM posts               WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM live_chat_messages  WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM livestreams         WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM user_category_preferences WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM refresh_tokens      WHERE user_id::text IN (SELECT id FROM bench_users);
DELETE FROM users               WHERE id::text IN (SELECT id FROM bench_users);
COMMIT;
SQL
echo "after:  users=$(q "SELECT COUNT(*) FROM users") bench=$(q "SELECT COUNT(*) FROM users WHERE email LIKE '%@bench.test'") videos=$(q "SELECT COUNT(*) FROM videos") processed_webhooks=$(q "SELECT COUNT(*) FROM processed_webhooks")"
