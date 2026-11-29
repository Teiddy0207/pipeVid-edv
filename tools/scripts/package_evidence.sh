#!/usr/bin/env bash
# Đóng gói bằng chứng nộp GVHD: snapshot mã nguồn, công cụ đo, dữ liệu thô
# (máy + VPS), thông tin môi trường, che token, MANIFEST.sha256.
#
#   bash bench/scripts/package_evidence.sh            # mặc định: VPS root@42.96.2.33
#   VPS=root@host INCLUDE_MEDIA=0 bash bench/scripts/package_evidence.sh
#
# Kiểm tra lại gói:  cd goi_bang_chung/evidence_<ngày> && sha256sum -c MANIFEST.sha256
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VPS="${VPS:-root@42.96.2.33}"
INCLUDE_MEDIA="${INCLUDE_MEDIA:-1}"
STAMP="$(date +%Y%m%d_%H%M)"
NAME="evidence_${STAMP}"
OUT="$ROOT/goi_bang_chung/$NAME"
REPOS=(backend frontend transcode view-sync live-agg)

mkdir -p "$OUT"/{01_nguon_ma,02_cong_cu_do,03_ket_qua_may,04_ket_qua_vps,05_moi_truong}
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# 1. Snapshot mã nguồn đúng commit đang deploy
log "1/6 snapshot mã nguồn"
{
  echo "| Repo | Remote | Commit | Tag | Ngày commit | File snapshot | sha256 |"
  echo "|---|---|---|---|---|---|---|"
  for r in "${REPOS[@]}"; do
    d="$ROOT/$r"
    c=$(git -C "$d" rev-parse HEAD); s=${c:0:7}
    t=$(git -C "$d" tag --points-at HEAD | paste -sd, -); t=${t:-"(không có tag)"}
    dt=$(git -C "$d" log -1 --format=%cI)
    rem=$(git -C "$d" remote get-url origin | sed -E 's#git@github-[a-z]+:#https://github.com/#; s#git@github.com:#https://github.com/#')
    dirty=$(git -C "$d" status --porcelain | wc -l)
    [ "$dirty" -ne 0 ] && log "  CẢNH BÁO: $r có $dirty file chưa commit (snapshot chỉ lấy commit)"
    f="${r}_${s}.tar.gz"
    git -C "$d" archive --format=tar.gz --prefix="${r}/" -o "$OUT/01_nguon_ma/$f" HEAD
    echo "| $r | $rem | \`$c\` | $t | $dt | $f | \`$(sha256sum "$OUT/01_nguon_ma/$f" | cut -c1-16)…\` |"
  done
} > "$OUT/01_nguon_ma/NGUON_MA.md"

# 2. Công cụ đo + fixture
log "2/6 công cụ đo"
cp -r "$ROOT/bench/scripts" "$ROOT/bench/cmd" "$OUT/02_cong_cu_do/"
mkdir -p "$OUT/02_cong_cu_do/k6"
cp "$ROOT"/bench/k6/*.js "$OUT/02_cong_cu_do/k6/"
cp "$ROOT/bench/Dockerfile.backend-sync" "$ROOT/bench/KE_HOACH_DO_B1_B2.md" "$ROOT/bench/README.md" "$OUT/02_cong_cu_do/"
[ -f "$ROOT/HUONG_DAN_DUNG.md" ] && cp "$ROOT/HUONG_DAN_DUNG.md" "$OUT/02_cong_cu_do/"
( "$ROOT/bench/k6/k6" version 2>/dev/null || true ) > "$OUT/02_cong_cu_do/k6_version.txt"
mkdir -p "$OUT/02_cong_cu_do/fixtures"
for m in "$ROOT"/bench/media/*.mp4; do
  [ "$INCLUDE_MEDIA" = 1 ] && cp "$m" "$OUT/02_cong_cu_do/fixtures/"
  { echo "== $(basename "$m")"; sha256sum "$m" | cut -d' ' -f1
    ffprobe -v error -show_entries format=duration,bit_rate:stream=codec_name,width,height,r_frame_rate -of compact "$m" 2>/dev/null || true
  } >> "$OUT/02_cong_cu_do/fixtures/FIXTURES.txt"
done

# 3. Kết quả thô trên máy
log "3/6 kết quả trên máy (bench/results)"
cp -r "$ROOT/bench/results/." "$OUT/03_ket_qua_may/"

# 4. Kết quả thô trên VPS
log "4/6 kéo /opt/pipevid/evidence từ $VPS"
ssh "$VPS" 'tar czf - -C /opt/pipevid evidence' | tar xzf - -C "$OUT/04_ket_qua_vps"

# 5. Môi trường VPS (không lấy biến môi trường / secret)
log "5/6 môi trường VPS"
ssh "$VPS" 'set +e
  echo "# Thời điểm: $(date -Is)"; echo "## uname"; uname -a
  echo "## CPU"; lscpu | grep -E "Model name|^CPU\(s\)|Thread|MHz|Hypervisor"
  echo "## RAM"; free -h; echo "## Disk"; df -h / | tail -1
  echo "## Docker"; docker version --format "server {{.Server.Version}}"
  echo "## Container đang chạy (image + digest)"
  docker ps --format "{{.Names}}\t{{.Image}}\t{{.Status}}" | sort
  echo; for c in $(docker ps --format "{{.Names}}" | grep ^pipevid | sort); do
    img=$(docker inspect -f "{{.Image}}" "$c"); echo "$c  $(docker inspect -f "{{index .RepoDigests 0}}" "$img" 2>/dev/null || echo "$img")"; done
  echo "## FFmpeg trong worker"; docker exec pipevid-transcode-worker-1 ffmpeg -version 2>/dev/null | head -1
' > "$OUT/05_moi_truong/VPS.txt"
{ echo "# Máy sinh tải / máy chạy script: $(date -Is)"; uname -a; lscpu | grep -E "Model name|^CPU\(s\)"; free -h | head -2; node -v; } \
  > "$OUT/05_moi_truong/MAY_LOCAL.txt"

# 6. Che token + manifest
log "6/6 che token, tạo MANIFEST"
RED="$OUT/REDACTIONS.txt"; : > "$RED"
PAT='eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+|X-Amz-(Signature|Credential|Security-Token)=[^&" ]+|sk_live_[0-9a-f-]{6,}|([?&](token|sig|signature)=)[^&" ]+'
while IFS= read -r -d '' f; do
  n=$(grep -cE "$PAT" "$f" 2>/dev/null || true)
  if [ "${n:-0}" -gt 0 ]; then
    sed -E -i \
      -e 's/eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+/[REDACTED_JWT]/g' \
      -e 's/(X-Amz-(Signature|Credential|Security-Token)=)[^&" ]+/\1[REDACTED]/g' \
      -e 's/sk_live_[0-9a-f-]{6,}/sk_live_[REDACTED]/g' \
      -e 's/([?&](token|sig|signature)=)[^&" ]+/\1[REDACTED]/g' "$f"
    echo "${f#$OUT/}: $n dòng đã che" >> "$RED"
  fi
done < <(find "$OUT" -type f \( -name '*.log' -o -name '*.txt' -o -name '*.json' -o -name '*.jsonl' -o -name '*.md' -o -name '*.nohup' -o -name '*.csv' -o -name '*.html' \) -print0)
[ -s "$RED" ] || echo "Không tìm thấy token/URL ký nào." > "$RED"

cat > "$OUT/README.md" <<EOF
# Gói bằng chứng PipeVid — $STAMP

| Thư mục | Nội dung |
|---|---|
| 01_nguon_ma | Snapshot mã (git archive) đúng commit/tag đang chạy trên VPS — xem NGUON_MA.md |
| 02_cong_cu_do | Script đo, k6, pipebench, Dockerfile bench, fixture video (+ FIXTURES.txt) |
| 03_ket_qua_may | bench/results: kết quả, giải thích, cả các lần chạy hỏng (thư mục *_bug, *_first, rerun) |
| 04_ket_qua_vps | /opt/pipevid/evidence trên VPS: log nohup gốc, JSONL, k6 summary |
| 05_moi_truong | CPU/RAM/Docker/image digest của VPS và máy chạy script |
| REDACTIONS.txt | Danh sách file đã che token / URL ký / stream key |

Kiểm tra toàn vẹn: \`sha256sum -c MANIFEST.sha256\`
EOF

( cd "$OUT" && find . -type f ! -name MANIFEST.sha256 -print0 | sort -z | xargs -0 sha256sum > MANIFEST.sha256 )
( cd "$ROOT/goi_bang_chung" && tar czf "$NAME.tar.gz" "$NAME" && sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256" )
log "Xong: $OUT"
log "File nén: $ROOT/goi_bang_chung/$NAME.tar.gz ($(du -h "$ROOT/goi_bang_chung/$NAME.tar.gz" | cut -f1))"
cat "$RED"
