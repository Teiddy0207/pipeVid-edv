import json, csv, sys, datetime, collections, re
runs = []
for d in sys.argv[1:]:
    for l in open(f'{d}/b4_workers.jsonl'):
        r = json.loads(l); r['_dir'] = d; runs.append(r)
stats = collections.defaultdict(list)  # dir -> rows
for d in sys.argv[1:]:
    for row in csv.reader(open(f'{d}/docker_stats.csv')):
        if len(row) < 4: continue
        try: ts = float(row[0]); cpu = float(row[2].rstrip('%'))
        except: continue
        m = re.match(r'([\d.]+)(GiB|MiB|KiB|B)', row[3].split('/')[0].strip())
        mem = float(m.group(1)) * {'GiB': 1024, 'MiB': 1, 'KiB': 1/1024, 'B': 1/1048576}[m.group(2)] if m else 0
        stats[d].append((ts, row[1], cpu, mem))
def window(r):
    t0 = datetime.datetime.fromisoformat(r['ts']).timestamp(); return t0, t0 + r['wall_s']
out = collections.defaultdict(list)
for r in runs:
    t0, t1 = window(r)
    snap = collections.defaultdict(lambda: [0.0, 0.0])  # ts -> [worker cpu sum, worker mem sum]
    app = []
    for ts, name, cpu, mem in stats[r['_dir']]:
        if t0 <= ts <= t1:
            if name.startswith('bench-worker-'): s = snap[round(ts)]; s[0] += cpu; s[1] += mem
            elif name == 'bench-q': app.append((cpu, mem))
    wc = [v[0] for v in snap.values()]; wm = [v[1] for v in snap.values()]
    out[(r['n'], r['workers'])].append(dict(kind=r['kind'], t2=r['t2_s']['p95'], thr=r['throughput_job_per_min'],
        cpu=r['resources']['cpu_avg_pct'], cpupk=r['resources']['cpu_peak_pct'], ram=r['resources']['mem_used_peak_mb'],
        ff=r['resources']['rss_peak_mb'].get('ffmpeg', 0), wcpu=sum(wc)/len(wc) if wc else 0, wcpupk=max(wc) if wc else 0,
        wmem=max(wm) if wm else 0, appcpu=max((a[0] for a in app), default=0), appmem=max((a[1] for a in app), default=0), ok=r['ok'], failed=r['failed']))
f = lambda v, d=1: f"{v:,.{d}f}".replace(',', 'X').replace('.', ',').replace('X', '.')
rng = lambda xs, d=1: f(min(xs), d) if f(min(xs), d) == f(max(xs), d) else f"{f(min(xs), d)}–{f(max(xs), d)}"
print('n,w,reps,kinds,T2p95_s,thr,cpu_avg,cpu_peak,ram_peak_MB,ffmpeg_rss_MB,worker_cpu_avg,worker_cpu_peak,worker_mem_MB,api_cpu_peak,api_mem_MB,jobs_ok')
for k in sorted(out):
    v = out[k]; g = lambda key: [x[key] for x in v]
    print(';'.join([str(k[0]), str(k[1]), str(len(v)), '/'.join(sorted(x['kind'] for x in v)), rng(g('t2')), rng(g('thr'), 2), rng(g('cpu')), rng(g('cpupk')),
          rng(g('ram'), 0), rng(g('ff'), 0), rng(g('wcpu'), 0), rng(g('wcpupk'), 0), rng(g('wmem'), 0), rng(g('appcpu'), 0), rng(g('appmem'), 0), f"{sum(g('ok'))}/{sum(g('ok'))+sum(g('failed'))}"]))
