#!/usr/bin/env bash
# Dựng / cập nhật repo bằng chứng (git) để gửi GVHD:
#   bash bench/scripts/build_evidence_repo.sh [thư-mục-repo]   (mặc định goi_bang_chung/pipevid-evidence)
# Lấy: công cụ đo (mã nguồn, không kèm file chạy), bench/results (log, JSONL, ảnh),
# /opt/pipevid/evidence trên VPS, thông tin môi trường, commit/tag các repo mã nguồn.
# Che JWT / URL ký / stream key, tạo MANIFEST.sha256. Không commit, không push.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REPO="${1:-$ROOT/goi_bang_chung/pipevid-evidence}"
VPS="${VPS:-root@42.96.2.33}"
REPOS=(backend frontend transcode view-sync live-agg)
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

mkdir -p "$REPO"; cd "$REPO"
[ -d .git ] || git init -q -b main
# làm mới nội dung (giữ .git)
find . -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +

log "công cụ đo"
mkdir -p tools/k6 tools/cmd
cp -r "$ROOT/bench/scripts" tools/
cp "$ROOT"/bench/k6/*.js tools/k6/
for c in pipebench benchdash; do mkdir -p "tools/cmd/$c"; cp "$ROOT/bench/cmd/$c"/*.go "$ROOT/bench/cmd/$c"/go.* "tools/cmd/$c/" 2>/dev/null || true; done
cp "$ROOT/bench/Dockerfile.backend-sync" "$ROOT/bench/KE_HOACH_DO_B1_B2.md" tools/
cp "$ROOT/bench/README.md" tools/BENCH_README.md
cp "$ROOT/HUONG_DAN_DUNG.md" .
{ echo "# Video mẫu (fixture) — tải ở mục Release của repo"; echo
  echo "Sinh bằng \`ffmpeg testsrc2\` (nội dung tổng hợp), 1080p/30 fps + AAC. sha256:"; echo '```'
  for m in "$ROOT"/bench/media/*.mp4; do echo "$(sha256sum "$m" | cut -d' ' -f1)  $(basename "$m")  $(du -h "$m" | cut -f1)"; done
  echo '```'; } > tools/FIXTURES.md

log "kết quả trên máy (bench/results)"
mkdir -p results
cp -r "$ROOT/bench/results/." results/
rm -rf results/2026-11-29_screenshots   # lần chụp lỗi (thiếu dòng lệnh) — thay bằng 2026-11-29_anh_log

log "kết quả trên VPS (/opt/pipevid/evidence)"
mkdir -p results_vps
ssh "$VPS" 'tar czf - -C /opt/pipevid/evidence --exclude="2026-11-2[59]_abr*" --exclude="2026-11-29_*" .' | tar xzf - -C results_vps

log "môi trường"
mkdir -p moi_truong
ssh "$VPS" 'set +e; echo "# $(date -Is) $(hostname)"; uname -a; lscpu | grep -E "Model name|^CPU\(s\)|Hypervisor"; free -h; df -h / | tail -1
  docker version --format "docker {{.Server.Version}}"
  for c in $(docker ps --format "{{.Names}}" | grep ^pipevid | sort); do img=$(docker inspect -f "{{.Config.Image}}" $c); echo "$c  $img  $(docker image inspect -f "{{index .RepoDigests 0}}" $img 2>/dev/null)"; done
  docker exec pipevid-transcode-worker-1 ffmpeg -version 2>/dev/null | head -1' > moi_truong/VPS.txt

log "nguồn mã"
{ echo "| Repo | Commit | Tag | Ngày commit | Link |"; echo "|---|---|---|---|---|"
  for r in "${REPOS[@]}"; do d="$ROOT/$r"; c=$(git -C "$d" rev-parse HEAD)
    t=$(git -C "$d" tag --points-at HEAD | paste -sd, -)
    u=$(git -C "$d" remote get-url origin | sed -E 's#git@github-[a-z]+:#https://github.com/#; s#git@github.com:#https://github.com/#; s#\.git$##')
    echo "| $r | \`${c:0:7}\` | ${t:-—} | $(git -C "$d" log -1 --format=%cs) | $u/tree/$c |"; done; } > moi_truong/NGUON_MA.md

log "che token"
PAT='eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+|X-Amz-(Signature|Credential|Security-Token)=[^&" ]+|sk_live_[0-9a-f-]{6,}|[?&](token|sig|signature)=[^&" ]+'
: > REDACTIONS.txt
grep -rlIE "$PAT" --exclude-dir=.git . 2>/dev/null | while read -r f; do
  n=$(grep -cE "$PAT" "$f")
  sed -E -i -e 's/eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]+/[REDACTED_JWT]/g' \
    -e 's/(X-Amz-(Signature|Credential|Security-Token)=)[^&" ]+/\1[REDACTED]/g' -e 's/sk_live_[0-9a-f-]{6,}/sk_live_[REDACTED]/g' \
    -e 's/([?&](token|sig|signature)=)[^&" ]+/\1[REDACTED]/g' "$f"
  echo "$f: $n dòng" >> REDACTIONS.txt; done
[ -s REDACTIONS.txt ] || echo "Không có token / URL ký / stream key." > REDACTIONS.txt
[ -f "$ROOT/bench/scripts/EVIDENCE_README.md" ] && cp "$ROOT/bench/scripts/EVIDENCE_README.md" README.md
printf '*.mp4\n*.tar.gz\ntools/k6/k6\n' > .gitignore
find . -type f ! -path './.git/*' ! -name MANIFEST.sha256 -print0 | sort -z | xargs -0 sha256sum > MANIFEST.sha256
log "xong: $REPO ($(du -sh --exclude=.git . | cut -f1), $(wc -l < MANIFEST.sha256) file)"
cat REDACTIONS.txt
