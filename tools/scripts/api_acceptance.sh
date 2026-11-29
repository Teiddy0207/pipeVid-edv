#!/usr/bin/env bash
# Kiểm thử chấp nhận qua API thật (qua nginx công khai) cho các mục GVHD yêu cầu
# trong nhận xét 22/11/2026: khách bị chặn ở API bảo vệ, TC-03/04/05/24/25,
# quyền trên video của người khác, video riêng tư / không công khai (cả media
# HLS truy cập trực tiếp), chống trùng lượt xem 10 s / 60 s, và xóa video thì
# media còn hay mất. Mỗi bước in mã HTTP thật; PASS/FAIL so với kỳ vọng.
#
# Chạy trên server (cần docker để đọc DB, secrets.env để đọc MinIO riêng tư):
#   API=https://pipevid.quanh.top MINIO=https://media.quanh.top \
#   DB_CONTAINER=pipevid-db-1 VIDEO=bench/media/test_1080p_30s.mp4 \
#   bash bench/scripts/api_acceptance.sh
set -uo pipefail
source "$(dirname "$0")/lib.sh"

code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
authh() { echo "Authorization: Bearer $1"; }
ts() { date +%T.%3N; }
note() { echo "   [$(ts)] $*"; }

echo "== API acceptance against $API (run $RUN_ID) — $(date -Is) =="

# ---------------------------------------------------------------- khách
echo "-- G. Khách (không token) gọi API bảo vệ"
check "G1 GET /user/profile → 401" 401 "$(code "$V1/user/profile")"
check "G2 POST /studio/upload-url → 401" 401 "$(code -X POST "$V1/studio/upload-url" -H 'Content-Type: application/json' -d '{"title":"guest","file_name":"a.mp4"}')"
check "G3 POST /studio/confirm-upload → 401" 401 "$(code -X POST "$V1/studio/confirm-upload" -H 'Content-Type: application/json' -d '{"video_id":"x"}')"
check "G4 GET /studio/live/key → 401" 401 "$(code "$V1/studio/live/key")"
check "G5 GET /studio/videos → 401" 401 "$(code "$V1/studio/videos")"
check "G6 PUT /studio/videos/:id → 401" 401 "$(code -X PUT "$V1/studio/videos/00000000-0000-0000-0000-000000000000" -H 'Content-Type: application/json' -d '{"title":"hack"}')"
check "G7 DELETE /studio/videos/:id → 401" 401 "$(code -X DELETE "$V1/studio/videos/00000000-0000-0000-0000-000000000000")"
check "G8 token giả → 401" 401 "$(code "$V1/user/profile" -H "Authorization: Bearer abc.def.ghi")"

# ---------------------------------------------------------------- tài khoản
echo "-- Tạo 2 tài khoản A (chủ video) và B (người khác)"
EA="usera_$RUN_ID@bench.test"; EB="userb_$RUN_ID@bench.test"; PW=password123
check "đăng ký A → 201" 201 "$(code -X POST "$V1/auth/register" -H 'Content-Type: application/json' -d "{\"username\":\"usera_$RUN_ID\",\"email\":\"$EA\",\"password\":\"$PW\"}")"
check "đăng ký B → 201" 201 "$(code -X POST "$V1/auth/register" -H 'Content-Type: application/json' -d "{\"username\":\"userb_$RUN_ID\",\"email\":\"$EB\",\"password\":\"$PW\"}")"
LA=$(json_post "$V1/auth/login" "{\"email\":\"$EA\",\"password\":\"$PW\"}")
LB=$(json_post "$V1/auth/login" "{\"email\":\"$EB\",\"password\":\"$PW\"}")
TA=$(jq -r '.token // .access_token' <<<"$LA"); RA=$(jq -r '.refresh_token' <<<"$LA")
TB=$(jq -r '.token // .access_token' <<<"$LB")
check "A đăng nhập có access + refresh token" "true" "$([[ ${#TA} -gt 20 && ${#RA} -gt 10 ]] && echo true || echo false)"
UA=$(sql "SELECT id FROM users WHERE email='$EA'")
note "A id=$UA"

# ---------------------------------------------------------------- TC-04
echo "-- TC-04 Cập nhật hồ sơ"
NEWNAME="usera_edit_$RUN_ID"
check "TC-04 PUT /user/profile → 200" 200 "$(code -X PUT "$V1/user/profile" -H "$(authh "$TA")" -H 'Content-Type: application/json' -d "{\"username\":\"$NEWNAME\"}")"
check "TC-04 GET /user/profile trả tên mới" "$NEWNAME" "$(curl -s "$V1/user/profile" -H "$(authh "$TA")" | jq -r '.username // .data.username')"
check "TC-04 DB lưu tên mới" "$NEWNAME" "$(sql "SELECT username FROM users WHERE id='$UA'")"

# ---------------------------------------------------------------- TC-05
echo "-- TC-05 Cập nhật sở thích"
check "TC-05 PUT /user/preferences (Music, Gaming) → 200" 200 "$(code -X PUT "$V1/user/preferences" -H "$(authh "$TA")" -H 'Content-Type: application/json' -d '{"categories":["Music","Gaming"]}')"
P=$(curl -s "$V1/user/preferences" -H "$(authh "$TA")"); note "GET /user/preferences: $P"
check "TC-05 GET trả đúng 2 thể loại" "Gaming,Music" "$(jq -r '[(.categories // .data.categories // .)[]?] | map(tostring) | sort | join(",")' <<<"$P")"
check "TC-05 7 thể loại (quá 6) → 400" 400 "$(code -X PUT "$V1/user/preferences" -H "$(authh "$TA")" -H 'Content-Type: application/json' -d '{"categories":["Music","Gaming","Science","Travel","Film","Lifestyle","Music"]}')"
check "TC-05 feed cá nhân hóa → 200" 200 "$(code "$V1/videos/feed/personalized" -H "$(authh "$TA")")"

# ---------------------------------------------------------------- video của A
echo "-- A tải lên video chuẩn 30 s và chờ chuyển mã"
read -r VID RAWKEY <<<"$(upload_video "$TA" "$(sample_video)" "Acceptance $RUN_ID")"
check "confirm-upload → 200" 200 "$(confirm_upload "$TA" "$VID")"
note "video=$VID raw=$RAWKEY"
check "video complete" complete "$(wait_status "$TA" "$VID" 600)"
HLS=$(curl -s "$V1/videos/$VID" | jq -r .hls_url); note "hls_url=$HLS"
MASTER_URL="$MINIO$HLS"
V480="$MINIO${HLS%master.m3u8}v480p.m3u8"
SEG="$MINIO${HLS%master.m3u8}$(curl -s "$V480" | grep -m1 -v '^#')"
note "segment=$SEG"

# ---------------------------------------------------------------- lượt xem
echo "-- V. Chống trùng lượt xem (vé ≥10 s, 1 lượt / người / video / 60 s)"
V0=$(sql "SELECT views FROM videos WHERE id='$VID'")
T1=$(curl -s -X POST "$V1/videos/$VID/view-session" | jq -r .ticket)
note "vé 1 cấp lúc $(ts)"
R=$(curl -s -w ' %{http_code}' -X POST "$V1/videos/$VID/views" -H 'Content-Type: application/json' -d "{\"ticket\":\"$T1\"}")
check "V1 ghi nhận ngay (<10 s) → 425" 425 "${R##* }"
sleep 11
R=$(curl -s -X POST "$V1/videos/$VID/views" -H 'Content-Type: application/json' -d "{\"ticket\":\"$T1\"}"); note "sau 11 s: $R"
check "V2 sau 11 s → recorded=true" true "$(jq -r .recorded <<<"$R")"
R=$(curl -s -w ' %{http_code}' -X POST "$V1/videos/$VID/views" -H 'Content-Type: application/json' -d "{\"ticket\":\"$T1\"}"); note "dùng lại vé 1: $R"
check "V3 dùng lại vé đã đổi → không được tính" "false" "$(jq -r '.recorded // false' <<<"${R% *}" 2>/dev/null || echo false)"
T2=$(curl -s -X POST "$V1/videos/$VID/view-session" | jq -r .ticket); sleep 11
R=$(curl -s -X POST "$V1/videos/$VID/views" -H 'Content-Type: application/json' -d "{\"ticket\":\"$T2\"}"); note "vé 2 trong 60 s: $R"
check "V4 vé mới, cùng người, trong 60 s → recorded=false" false "$(jq -r .recorded <<<"$R")"
note "views trong DB trước=$V0; Redis chưa đồng bộ (view-sync 2 phút) — đọc lại ở cuối"

# ---------------------------------------------------------------- TC-24
echo "-- TC-24 Sửa video (chủ và người khác)"
check "TC-24 A sửa tiêu đề → 200" 200 "$(code -X PUT "$V1/studio/videos/$VID" -H "$(authh "$TA")" -H 'Content-Type: application/json' -d "{\"title\":\"Acceptance edited $RUN_ID\"}")"
check "TC-24 DB có tiêu đề mới" "Acceptance edited $RUN_ID" "$(sql "SELECT title FROM videos WHERE id='$VID'")"
CB=$(code -X PUT "$V1/studio/videos/$VID" -H "$(authh "$TB")" -H 'Content-Type: application/json' -d '{"title":"B hijack"}')
note "B sửa video của A → HTTP $CB"
check "TC-24 B sửa video của A bị từ chối (403/404)" true "$([[ $CB == 403 || $CB == 404 ]] && echo true || echo false)"
check "TC-24 DB không đổi sau lệnh của B" "Acceptance edited $RUN_ID" "$(sql "SELECT title FROM videos WHERE id='$VID'")"

# ---------------------------------------------------------------- không công khai
echo "-- U. Không công khai (unlisted)"
check "A đặt unlisted → 200" 200 "$(code -X PUT "$V1/studio/videos/$VID" -H "$(authh "$TA")" -H 'Content-Type: application/json' -d '{"visibility":"unlisted"}')"
check "U1 không có trong danh sách công khai" 0 "$(curl -s "$V1/videos/?limit=100" | jq --arg v "$VID" '[.data[]? | select(.id==$v)] | length')"
check "U2 khách mở bằng link → 200" 200 "$(code "$V1/videos/$VID")"

# ---------------------------------------------------------------- riêng tư
echo "-- P. Riêng tư (private): metadata và media"
check "A đặt private → 200" 200 "$(code -X PUT "$V1/studio/videos/$VID" -H "$(authh "$TA")" -H 'Content-Type: application/json' -d '{"visibility":"private"}')"
check "P1 khách GET /videos/:id → 404" 404 "$(code "$V1/videos/$VID")"
check "P2 B GET /videos/:id → 404" 404 "$(code "$V1/videos/$VID" -H "$(authh "$TB")")"
check "P3 A (chủ) GET /videos/:id → 200" 200 "$(code "$V1/videos/$VID" -H "$(authh "$TA")")"
STORED="$MINIO/hls-streams/videos/$VID"
PM=$(code "$STORED/master.m3u8"); PS=$(code "$STORED/$(basename "$SEG")")
note "khách mở đường dẫn lưu trữ gốc /hls-streams/...: master → $PM ; segment → $PS"
check "P4 khách mở thẳng master.m3u8 (đường dẫn gốc) bị chặn" "403" "$PM"
check "P5 khách tải thẳng segment (đường dẫn gốc) bị chặn" "403" "$PS"
FORGED=$(sed -E 's#/s/[^/]+/#/s/AAAAAAAAAAAAAAAAAAAAAA/#' <<<"$MASTER_URL")
check "P6 link giả (token sai) bị chặn" "403" "$(code "$FORGED")"
check "P7 B không lấy được hls_url mới (API 404)" 404 "$(code "$V1/videos/$VID" -H "$(authh "$TB")")"
OLD=$(code "$MASTER_URL")
note "link có chữ ký đã cấp lúc video còn công khai, sau khi chuyển riêng tư → $OLD (hết hạn lúc $(date -d @"$(sed -E 's#.*/s/[^/]+/([0-9]+)/.*#\1#' <<<"$MASTER_URL")" +%T))"
check "P8 link cấp TRƯỚC khi chuyển riêng tư còn hiệu lực đến hạn (giới hạn đã biết, ghi nhận)" "200" "$OLD"

# ---------------------------------------------------------------- TC-25
echo "-- TC-25 Xóa video"
CB=$(code -X DELETE "$V1/studio/videos/$VID" -H "$(authh "$TB")"); note "B xóa video của A → HTTP $CB"
check "TC-25 B xóa video của A bị từ chối (403/404)" true "$([[ $CB == 403 || $CB == 404 ]] && echo true || echo false)"
check "TC-25 video vẫn còn sau lệnh của B" 1 "$(sql "SELECT COUNT(*) FROM videos WHERE id='$VID'")"
CA=$(code -X DELETE "$V1/studio/videos/$VID" -H "$(authh "$TA")"); note "A xóa → HTTP $CA"
check "TC-25 A xóa video của mình → 2xx" true "$([[ $CA == 200 || $CA == 204 ]] && echo true || echo false)"
check "TC-25 GET /videos/:id sau xóa → 404" 404 "$(code "$V1/videos/$VID" -H "$(authh "$TA")")"
check "TC-25 không còn trong Studio của A" 0 "$(curl -s "$V1/studio/videos" -H "$(authh "$TA")" | jq --arg v "$VID" '[(.data // .)[]? | select(.id==$v)] | length')"
note "DB sau xóa: $(sql "SELECT COUNT(*) FROM videos WHERE id='$VID'") dòng videos"
DM=$(code "$MASTER_URL"); DS=$(code "$SEG")
RAWC=$(code -I --aws-sigv4 "aws:amz:us-east-1:s3" --user "$MINIO_ROOT_USER:$MINIO_ROOT_PASSWORD" "http://127.0.0.1:9000/raw-videos/$RAWKEY")
HLSN=$(code -I --aws-sigv4 "aws:amz:us-east-1:s3" --user "$MINIO_ROOT_USER:$MINIO_ROOT_PASSWORD" "http://127.0.0.1:9000/hls-streams/videos/$VID/master.m3u8")
note "sau xóa: link có chữ ký cũ master → $DM ; segment → $DS ; MinIO hls-streams/videos/$VID/master.m3u8 → $HLSN ; raw-videos → $RAWC"
check "TC-25 link có chữ ký cũ không còn phát được sau khi xóa" "404" "$DM"
check "TC-25 tệp HLS bị gỡ khỏi MinIO" "404" "$HLSN"
check "TC-25 tệp gốc bị gỡ khỏi MinIO" "404" "$RAWC"

# ---------------------------------------------------------------- TC-03
echo "-- TC-03 Đăng xuất: phiên trình duyệt và refresh token phía server"
check "TC-03 logout → 204" 204 "$(code -X POST "$V1/auth/logout" -H 'Content-Type: application/json' -d "{\"refresh_token\":\"$RA\"}")"
check "TC-03 refresh bằng token đã đăng xuất → 401" 401 "$(code -X POST "$V1/auth/refresh" -H 'Content-Type: application/json' -d "{\"refresh_token\":\"$RA\"}")"
AC=$(code "$V1/user/profile" -H "$(authh "$TA")")
note "access token cũ sau logout gọi /user/profile → $AC (JWT không trạng thái, hết hạn sau JWT_TOKEN_EXPIRY=1h)"
check "TC-03 access token cũ còn hiệu lực đến khi hết hạn (ghi nhận, không phải lỗi chặn)" 200 "$AC"

finish
