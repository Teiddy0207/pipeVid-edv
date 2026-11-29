#!/usr/bin/env bash
# Create the two buckets of the stack and give them the same access policy the
# dev stack uses, on a fresh MinIO (the services only create buckets lazily and
# never set a policy, so a first upload would otherwise be refused).
#
#   raw-videos   anonymous read / write / delete  — the browser uploads straight
#                                                   to it (upload URL, no signature)
#   hls-streams  anonymous read / write / delete  — players fetch HLS from it
#
# DEV / BENCH ONLY: anonymous write is acceptable while MinIO listens on
# 127.0.0.1 (the VPS setup binds every published port to localhost). Before
# exposing MinIO to the internet, replace this with presigned PUT URLs.
#
# Usage:  bench/scripts/minio_buckets.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT/backend/.env}"
MINIO="${MINIO:-http://localhost:9000}"
env_get() { grep -E "^$1=" "$ENV_FILE" | tail -1 | cut -d= -f2-; }
USER_="${MINIO_ROOT_USER:-$(env_get MINIO_ROOT_USER)}"
PASS_="${MINIO_ROOT_PASSWORD:-$(env_get MINIO_ROOT_PASSWORD)}"
s3() { curl -s -o /dev/null -w '%{http_code}' --aws-sigv4 "aws:amz:us-east-1:s3" --user "$USER_:$PASS_" "$@"; }

policy() { # policy <bucket>
	cat <<JSON
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Principal":{"AWS":["*"]},"Action":["s3:GetBucketLocation","s3:ListBucket","s3:ListBucketMultipartUploads"],"Resource":["arn:aws:s3:::$1"]},
 {"Effect":"Allow","Principal":{"AWS":["*"]},"Action":["s3:GetObject","s3:PutObject","s3:DeleteObject","s3:AbortMultipartUpload","s3:ListMultipartUploadParts"],"Resource":["arn:aws:s3:::$1/*"]}]}
JSON
}

for b in raw-videos hls-streams; do
	code=$(s3 -X PUT "$MINIO/$b")                      # 200 created, 409 already owned
	[[ "$code" == 200 || "$code" == 409 ]] || { echo "create $b -> HTTP $code" >&2; exit 1; }
	code=$(s3 -X PUT "$MINIO/$b?policy" -H 'Content-Type: application/json' --data-binary "$(policy "$b")")
	[[ "$code" == 204 || "$code" == 200 ]] || { echo "policy $b -> HTTP $code" >&2; exit 1; }
	echo "bucket $b ready"
done
