#!/usr/bin/env python3
"""Turn bench/results/*.jsonl into the markdown tables of bench/results/tables.md.

Reads only what the experiments wrote; prints nothing for a file that is
missing. Usage:  python3 bench/scripts/make_tables.py > bench/results/tables.md
"""
import json
import pathlib
import sys

RES = pathlib.Path(__file__).resolve().parents[1] / "results"


def load(name):
    p = RES / name
    if not p.exists():
        return []
    return [json.loads(line) for line in p.read_text().splitlines() if line.strip()]


def f(x, nd=1):
    return f"{x:.{nd}f}" if isinstance(x, (int, float)) else "-"


def b1(kind, title):
    q = {r["n"]: r for r in load("b1_queue.jsonl") if r["kind"] == kind}
    s = {r["n"]: r for r in load("b1_sync.jsonl") if r["kind"] == kind}
    if not q and not s:
        return
    print(f"### {title}\n")
    print("| Số job đồng thời | Chế độ | confirm-upload p50 (ms) | **confirm-upload p95 (ms)** | T2 p50 (s) | T2 p95 (s) | Thời gian xong cả lô (s) | Throughput (job/phút) | Thành công | CPU TB / đỉnh (%) |")
    print("|---:|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    for n in sorted(set(q) | set(s)):
        for label, d in (("queue (NATS)", q.get(n)), ("sync (inline)", s.get(n))):
            if not d:
                continue
            print(
                f"| {n} | {label} | {f(d['confirm_upload_ms']['p50'])} | **{f(d['confirm_upload_ms']['p95'])}** | "
                f"{f(d['t2_s']['p50'])} | {f(d['t2_s']['p95'])} | {f(d['wall_s'])} | {f(d['throughput_job_per_min'])} | "
                f"{d['ok']}/{d['n']} | {f(d['resources']['cpu_avg_pct'], 0)} / {f(d['resources']['cpu_peak_pct'], 0)} |"
            )
    print()


def b1_breakdown():
    q = [r for r in load("b1_queue.jsonl") if r["kind"] == "B1"]
    if not q:
        return
    print("### B3a — T2 tách theo giai đoạn (chế độ queue, 1 worker)\n")
    print("| Số job | Chờ trong queue p50 / p95 (s) | Transcode p50 / p95 (s) | T2 p50 / p95 (s) |")
    print("|---:|---:|---:|---:|")
    for d in sorted(q, key=lambda r: r["n"]):
        print(f"| {d['n']} | {f(d['queue_wait_s']['p50'])} / {f(d['queue_wait_s']['p95'])} | {f(d['transcode_s']['p50'])} / {f(d['transcode_s']['p95'])} | {f(d['t2_s']['p50'])} / {f(d['t2_s']['p95'])} |")
    print()


def b2():
    rows = load("b2_redis.jsonl") + load("b2_direct_db.jsonl")
    if not rows:
        return
    print("### B2 — View counter: Redis batch vs ghi thẳng DB\n")
    print("| Mode | Tải đặt (req/s) | Thực tế (req/s) | p50 (ms) | **p95 (ms)** | p99 (ms) | Lỗi (non-200) | Bị bỏ (dropped) | Gửi/ghi nhận | Hệ thống đếm | **Mất đếm** | Trễ tới khi DB đủ (s) | CPU TB / đỉnh (%) |")
    print("|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    order = {"redis": 0, "direct_db": 1}
    for d in sorted(rows, key=lambda r: (order[r["mode"]], r["rate_target"])):
        lat = d["latency_ms"]
        res = d.get("resources", {})
        name = "Redis INCR + batch" if d["mode"] == "redis" else "UPDATE trực tiếp"
        lag = f(d["db_lag_s"]) if d["db_lag_s"] >= 0 else "quá hạn"
        print(
            f"| {name} | {d['rate_target']} | {f(d['achieved_rps'])} | {f(lat['p50'], 2)} | **{f(lat['p95'], 2)}** | {f(lat['p99'], 2)} | "
            f"{d['non_200']} | {d['dropped_iterations']} | {d['requests']}/{d['recorded']} | {d['counted']} | **{d['lost']}** | {lag} | "
            f"{f(res.get('cpu_avg_pct'), 0)} / {f(res.get('cpu_peak_pct'), 0)} |"
        )
    print()


def b4():
    rows = [r for r in load("b4_workers.jsonl")]
    if not rows:
        return
    print("### B4 — Tài nguyên theo số worker (queue, cùng một lô job)\n")
    print("| Worker | Số job | Xong cả lô (s) | Throughput (job/phút) | T2 p95 (s) | CPU TB / đỉnh (%) | RAM hệ thống đỉnh (MB) | RSS ffmpeg đỉnh (MB) | RSS worker đỉnh (MB) |")
    print("|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for d in sorted(rows, key=lambda r: (r["n"], r["workers"])):
        r = d["resources"]
        print(
            f"| {d['workers']} | {d['n']} | {f(d['wall_s'])} | {f(d['throughput_job_per_min'])} | {f(d['t2_s']['p95'])} | "
            f"{f(r['cpu_avg_pct'], 0)} / {f(r['cpu_peak_pct'], 0)} | {f(r['mem_used_peak_mb'], 0)} | "
            f"{f(r['rss_peak_mb'].get('ffmpeg'), 0)} | {f(r['rss_peak_mb'].get('pipevid-transco'), 0)} |"
        )
    print()


def hls():
    rows = load("b3_hls.jsonl")
    if not rows:
        return
    print("### B3b — Độ trễ lấy HLS từ object storage (localhost, ms)\n")
    print("| Tài nguyên | p50 | p95 | p99 | max |")
    print("|---|---:|---:|---:|---:|")
    d = rows[-1]
    for key, name in (
        ("master_playlist_ms", "master.m3u8"),
        ("variant_playlist_ms", "playlist 480p"),
        ("segment_ttfb_ms", "segment 480p — byte đầu (TTFB)"),
        ("segment_download_ms", "segment 480p — tải xong"),
        ("cold_start_ms", "khởi động nguội: master → playlist → segment đầu"),
    ):
        s = d[key]
        print(f"| {name} | {f(s['p50'], 2)} | {f(s['p95'], 2)} | {f(s['p99'], 2)} | {f(s['max'], 2)} |")
    print(f"\n{d['segments_in_480p']} segment 4 s, {d['renditions']} rendition.\n")


if __name__ == "__main__":
    b1("B1", "B1 — Clip 30 s / 1080p: p95 API upload và thời gian transcode, queue vs đồng bộ")
    b1("B1-120s", "B1' — Clip 120 s / 1080p (giới hạn trên của đề cương)")
    b1_breakdown()
    b2()
    b4()
    hls()
