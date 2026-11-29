#!/usr/bin/env bash
# Isolated local SRS test. Does not use application secrets or production containers.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TEST_DIR=$(mktemp -d /tmp/pipevid-live-smoke.XXXXXX)
TEST_NAME="pipevid-live-smoke-$$"
cleanup() {
  docker rm -f "$TEST_NAME" >/dev/null 2>&1 || true
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT
python3 - "$ROOT/backend/srs/live.conf.tpl" "$TEST_DIR/live.conf" <<'PY'
import re,sys
from pathlib import Path
s=Path(sys.argv[1]).read_text()
s=re.sub(r'    http_hooks \{.*?\n    \}', '', s, flags=re.S)
for name in ['TRANSCODE','720','480']:
    s=s.replace('__LIVE_'+name+'_ENABLED__','on')
Path(sys.argv[2]).write_text(s)
PY
docker run -d --name "$TEST_NAME" \
  -p 127.0.0.1::1985 -p 127.0.0.1::8080 \
  -v "$TEST_DIR/live.conf:/usr/local/srs/conf/pipevid-smoke.conf:ro" \
  "${SRS_IMAGE:-ossrs/srs:5}" ./objs/srs -c conf/pipevid-smoke.conf >/dev/null
API_PORT=$(docker port "$TEST_NAME" 1985/tcp | sed 's/.*://')
HTTP_PORT=$(docker port "$TEST_NAME" 8080/tcp | sed 's/.*://')
# Publish from inside SRS: its engine uses the port from the RTMP tcUrl.
docker exec "$TEST_NAME" ./objs/ffmpeg/bin/ffmpeg -hide_banner -loglevel error \
  -re -f lavfi -i testsrc2=size=1920x1080:rate=25 \
  -f lavfi -i sine=frequency=440:sample_rate=48000 -t 90 \
  -c:v libx264 -preset ultrafast -threads 2 -g 50 -keyint_min 50 \
  -sc_threshold 0 -pix_fmt yuv420p -c:a aac -f flv \
  rtmp://127.0.0.1:1935/live/smokecheck >"$TEST_DIR/publisher.log" 2>&1 &
for attempt in $(seq 1 45); do
  if curl -fs "http://127.0.0.1:$HTTP_PORT/abr/smokecheck_720.m3u8" | grep -q '#EXTINF' && \
     curl -fs "http://127.0.0.1:$HTTP_PORT/abr/smokecheck_480.m3u8" | grep -q '#EXTINF'; then
    cd "$ROOT/backend"
    TEST_LIVE_SRS_API="http://127.0.0.1:$API_PORT" \
    TEST_LIVE_SRS_HTTP="http://127.0.0.1:$HTTP_PORT" \
    TEST_LIVE_SRS_KEY=smokecheck go test -count=1 -v ./pkg/srs -run TestLiveIntegration
    exit 0
  fi
  sleep 1
done
cat "$TEST_DIR/publisher.log" >&2
docker logs --tail 40 "$TEST_NAME" >&2
exit 1
