// k6: transcode pipeline load test (B1) — the real upload → confirm → playable
// flow, one job per VU, all VUs starting together.
//
// Measured:  confirm_upload_ms  latency of POST /studio/confirm-upload (the call that
//                               starts the transcode; the "p95 upload" of the proposal)
//            t2_s               upload confirmed → status "complete", seen by the client
//            transcode_ok       share of jobs that reached "complete"
//
// The main experiment runner is bench/cmd/pipebench (it also reads the
// database timestamps and samples CPU/RAM); this script is the k6 equivalent
// used to cross-check it. Each VU holds the clip in memory, so keep N small
// with k6 (≤ 20 × 20 MB).
//
// CLIP is relative to this script (k6's open()); an absolute path also works.
// Usage:  bench/k6/k6 run -e N=5 -e CLIP=../media/test_1080p_30s.mp4 bench/k6/transcode.js
import http from 'k6/http';
import { sleep } from 'k6';
import { Counter, Rate, Trend } from 'k6/metrics';

const N = Number(__ENV.N || 1);
const BASE = __ENV.BASE_URL || 'http://localhost:8080';
const CLIP = open(__ENV.CLIP || '../media/test_1080p_30s.mp4', 'b');
const TIMEOUT = __ENV.TIMEOUT || '40m';

const confirmMs = new Trend('confirm_upload_ms', true);
const uploadUrlMs = new Trend('upload_url_ms', true);
const t2 = new Trend('t2_s');
const transcodeOk = new Rate('transcode_ok');
const jobs = new Counter('jobs');

export const options = {
  scenarios: {
    burst: { executor: 'per-vu-iterations', vus: N, iterations: 1, maxDuration: '60m' },
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  const id = `k6_${Date.now()}`;
  const creds = { username: id, email: `${id}@bench.test`, password: 'password123' };
  http.post(`${BASE}/v1/auth/register`, JSON.stringify(creds), { headers: { 'Content-Type': 'application/json' } });
  const login = http.post(`${BASE}/v1/auth/login`, JSON.stringify({ email: creds.email, password: creds.password }), {
    headers: { 'Content-Type': 'application/json' },
  });
  return { token: login.json('token') };
}

export default function (data) {
  const auth = { Authorization: `Bearer ${data.token}`, 'Content-Type': 'application/json' };
  jobs.add(1);

  const up = http.post(
    `${BASE}/v1/studio/upload-url`,
    JSON.stringify({ title: `k6 ${__VU}`, file_name: 'clip.mp4', visibility: 'public' }),
    { headers: auth, timeout: TIMEOUT },
  );
  uploadUrlMs.add(up.timings.duration);
  if (up.status < 200 || up.status >= 300) return transcodeOk.add(false);
  const videoId = up.json('video_id');

  const put = http.put(up.json('upload_url'), CLIP, { headers: { 'Content-Type': 'video/mp4' }, timeout: TIMEOUT });
  if (put.status < 200 || put.status >= 300) {
    console.error(`PUT to storage -> ${put.status} ${put.error || ''}`);
    return transcodeOk.add(false);
  }

  const t0 = Date.now();
  const conf = http.post(`${BASE}/v1/studio/confirm-upload`, JSON.stringify({ video_id: videoId }), {
    headers: auth,
    timeout: TIMEOUT,
  });
  confirmMs.add(conf.timings.duration);
  if (conf.status < 200 || conf.status >= 300) return transcodeOk.add(false);

  for (let i = 0; i < 7200; i++) {
    const st = http.get(`${BASE}/v1/videos/${videoId}`, { headers: auth, timeout: TIMEOUT }).json('status');
    if (st === 'complete') {
      t2.add((Date.now() - t0) / 1000);
      return transcodeOk.add(true);
    }
    if (st === 'failed') return transcodeOk.add(false);
    sleep(0.5);
  }
  transcodeOk.add(false);
}
