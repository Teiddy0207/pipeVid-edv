// k6: B2 as logged-in viewers through the normal ticket flow (GVHD 22/11 §4.1).
//
// Entries come from `pipebench authtickets`: entry i = (video, one-time ticket,
// viewer token index, pair index). Every entry of the valid set is a distinct
// (viewer, video) pair, so every HTTP 200 must be `recorded: true`; in the
// duplicate set each pair appears DUP times and only one may be recorded.
// constant-arrival-rate: if the server cannot keep up k6 reports
// dropped_iterations instead of silently sending less. Only HTTP 200 counts.
//
//   k6 run -e BASE_URL=http://127.0.0.1:18081 -e RATE=500 -e DURATION=30s \
//          -e ENTRIES=entries.json -e TOKENS=tokens.json -e OUT=summary.json \
//          -e LOG=recorded.csv bench/k6/views_auth.js
import http from 'k6/http';
import exec from 'k6/execution';
import { SharedArray } from 'k6/data';
import { Counter, Trend } from 'k6/metrics';

const RATE = Number(__ENV.RATE || 100);
const DURATION = __ENV.DURATION || '30s';
const BASE = __ENV.BASE_URL || 'http://localhost:8080';

const entries = new SharedArray('entries', () => JSON.parse(open(__ENV.ENTRIES || 'entries.json')));
const tokens = new SharedArray('tokens', () => JSON.parse(open(__ENV.TOKENS || 'tokens.json')));

const viewRecorded = new Counter('view_recorded');
const viewNotRecorded = new Counter('view_not_recorded');
const viewNon200 = new Counter('view_non_200');
const exhausted = new Counter('entries_exhausted');
const viewMs = new Trend('view_api_ms', true);

export const options = {
  scenarios: {
    views: {
      executor: 'constant-arrival-rate',
      rate: RATE,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: Math.max(50, Math.ceil(RATE / 4)),
      maxVUs: RATE * 2 + 100,
    },
  },
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
  discardResponseBodies: false,
};

export default function () {
  const i = exec.scenario.iterationInTest;
  if (i >= entries.length) {
    exhausted.add(1);
    return;
  }
  const e = entries[i];
  const res = http.post(`${BASE}/v1/videos/${e.v}/views`, JSON.stringify({ ticket: e.k }), {
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${tokens[e.t]}` },
    tags: { name: 'RecordView' },
  });
  viewMs.add(res.timings.duration);
  if (res.status !== 200) {
    viewNon200.add(1);
    console.log(`R,${i},${e.p},${res.status},`);
    return;
  }
  const rec = res.json('recorded') === true;
  (rec ? viewRecorded : viewNotRecorded).add(1);
  // Client-side log (independent of the counter under test): entry, pair, outcome.
  console.log(`R,${i},${e.p},200,${rec ? 1 : 0}`);
}

function m(data, name, key) {
  const x = data.metrics[name];
  return x && x.values[key] !== undefined ? x.values[key] : 0;
}

export function handleSummary(data) {
  const s = {
    rate_target: RATE,
    duration: DURATION,
    entries: entries.length,
    requests: m(data, 'http_reqs', 'count'),
    achieved_rps: Math.round(m(data, 'http_reqs', 'rate') * 10) / 10,
    dropped_iterations: m(data, 'dropped_iterations', 'count'),
    recorded: m(data, 'view_recorded', 'count'),
    not_recorded: m(data, 'view_not_recorded', 'count'),
    non_200: m(data, 'view_non_200', 'count'),
    entries_exhausted: m(data, 'entries_exhausted', 'count'),
    latency_ms: {
      avg: m(data, 'view_api_ms', 'avg'), p50: m(data, 'view_api_ms', 'med'), p90: m(data, 'view_api_ms', 'p(90)'),
      p95: m(data, 'view_api_ms', 'p(95)'), p99: m(data, 'view_api_ms', 'p(99)'), max: m(data, 'view_api_ms', 'max'),
    },
    max_vus: m(data, 'vus_max', 'max'),
  };
  const out = {
    stdout: `target ${RATE}/s ${DURATION}: sent ${s.requests} (${s.achieved_rps}/s) recorded ${s.recorded} not_recorded ${s.not_recorded} non200 ${s.non_200} dropped ${s.dropped_iterations} p95 ${s.latency_ms.p95.toFixed(1)} ms\n`,
  };
  if (__ENV.OUT) out[__ENV.OUT] = JSON.stringify(s, null, 2);
  return out;
}
