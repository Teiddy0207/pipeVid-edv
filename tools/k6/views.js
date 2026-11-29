// k6: view-counter load test (B2) — the real request, at a fixed arrival rate.
//
// What it does differently from the first version of this script:
//  * every request redeems a REAL one-time ticket (made beforehand by
//    `pipebench tickets`), so the measured call is the genuine
//    POST /v1/videos/:id/views and not a rejected one;
//  * every request is a distinct anonymous viewer (unique User-Agent), so the
//    60 s dedup does not swallow requests and the correct count is known:
//    one view per request;
//  * constant-arrival-rate: the generator sends RATE req/s whatever the server
//    does; if it cannot keep up k6 reports `dropped_iterations` instead of
//    silently sending less;
//  * only HTTP 200 counts as success — a 429 or a 5xx is an error, not "valid".
//
// Usage (see bench/scripts/run_b2.sh, which also checks the final counts):
//   k6 run -e RATE=1000 -e DURATION=30s -e VIDEO_ID=<id> -e TICKETS_FILE=tickets.json \
//          -e OUT=result.json bench/k6/views.js
import http from 'k6/http';
import exec from 'k6/execution';
import { SharedArray } from 'k6/data';
import { Counter, Trend } from 'k6/metrics';

const RATE = Number(__ENV.RATE || 100);
const DURATION = __ENV.DURATION || '30s';
const BASE = __ENV.BASE_URL || 'http://localhost:8080';
const VIDEO_ID = __ENV.VIDEO_ID;
const RUN_ID = __ENV.RUN_ID || String(Date.now());

const tickets = new SharedArray('tickets', () => JSON.parse(open(__ENV.TICKETS_FILE || 'tickets.json')));

const viewRecorded = new Counter('view_recorded');
const viewNotRecorded = new Counter('view_not_recorded');
const viewNon200 = new Counter('view_non_200');
const ticketExhausted = new Counter('ticket_exhausted');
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
};

export function setup() {
  if (!VIDEO_ID) throw new Error('VIDEO_ID is required');
}

export default function () {
  const i = exec.scenario.iterationInTest;
  if (i >= tickets.length) {
    ticketExhausted.add(1);
    return;
  }
  const res = http.post(`${BASE}/v1/videos/${VIDEO_ID}/views`, JSON.stringify({ ticket: tickets[i] }), {
    headers: { 'Content-Type': 'application/json', 'User-Agent': `pipevid-bench/${RUN_ID}/${i}` },
    tags: { name: 'RecordView' },
  });
  viewMs.add(res.timings.duration);
  if (res.status !== 200) {
    viewNon200.add(1);
    return;
  }
  if (res.json('recorded') === true) viewRecorded.add(1);
  else viewNotRecorded.add(1);
}

function m(data, name, key) {
  const x = data.metrics[name];
  return x && x.values[key] !== undefined ? x.values[key] : 0;
}

export function handleSummary(data) {
  const summary = {
    rate_target: RATE,
    duration: DURATION,
    requests: m(data, 'http_reqs', 'count'),
    achieved_rps: Math.round(m(data, 'http_reqs', 'rate') * 10) / 10,
    dropped_iterations: m(data, 'dropped_iterations', 'count'),
    recorded: m(data, 'view_recorded', 'count'),
    not_recorded: m(data, 'view_not_recorded', 'count'),
    non_200: m(data, 'view_non_200', 'count'),
    ticket_exhausted: m(data, 'ticket_exhausted', 'count'),
    latency_ms: {
      avg: m(data, 'view_api_ms', 'avg'),
      p50: m(data, 'view_api_ms', 'med'),
      p90: m(data, 'view_api_ms', 'p(90)'),
      p95: m(data, 'view_api_ms', 'p(95)'),
      p99: m(data, 'view_api_ms', 'p(99)'),
      max: m(data, 'view_api_ms', 'max'),
    },
    max_vus: m(data, 'vus_max', 'max'),
  };
  const text =
    `target ${RATE} req/s for ${DURATION}: sent ${summary.requests} (${summary.achieved_rps}/s), ` +
    `recorded ${summary.recorded}, non-200 ${summary.non_200}, dropped ${summary.dropped_iterations}\n` +
    `latency ms: avg ${summary.latency_ms.avg.toFixed(2)}  p50 ${summary.latency_ms.p50.toFixed(2)}  ` +
    `p95 ${summary.latency_ms.p95.toFixed(2)}  p99 ${summary.latency_ms.p99.toFixed(2)}  max ${summary.latency_ms.max.toFixed(2)}\n`;
  const out = { stdout: text };
  if (__ENV.OUT) out[__ENV.OUT] = JSON.stringify(summary, null, 2);
  return out;
}
