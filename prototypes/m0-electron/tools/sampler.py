#!/usr/bin/env python3
"""M0 外部采样器：按进程树统计 CPU%（基于 cputime 差分）、RSS 之和，输出 JSONL。
用法：sampler.py --root <pid> --out file.jsonl --interval 5 --duration 180
"""
import argparse, json, os, subprocess, time

def parse_time(t):
    # ps time 格式: [[dd-]hh:]mm:ss[.ss]
    t = t.strip()
    days = 0
    if '-' in t:
        d, t = t.split('-', 1)
        days = int(d)
    parts = t.split(':')
    sec = 0.0
    for p in parts:
        sec = sec * 60 + float(p)
    return days * 86400 + sec

def snapshot():
    out = subprocess.check_output(['ps', '-axo', 'pid=,ppid=,time=,rss=,comm=']).decode('utf-8', 'replace')
    procs = {}
    for line in out.splitlines():
        parts = line.strip().split(None, 4)
        if len(parts) < 5:
            continue
        try:
            pid = int(parts[0]); ppid = int(parts[1]); t = parse_time(parts[2]); rss = int(parts[3])
        except ValueError:
            continue
        procs[pid] = {'ppid': ppid, 'time': t, 'rss': rss, 'comm': parts[4]}
    return procs

def tree(procs, root):
    res = []
    if root not in procs:
        return res
    res.append(root)
    changed = True
    while changed:
        changed = False
        for pid, p in procs.items():
            if p['ppid'] in res and pid not in res:
                res.append(pid); changed = True
    return res

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', type=int, required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--interval', type=float, default=5.0)
    ap.add_argument('--duration', type=float, default=180.0)
    ap.add_argument('--extra', default='', help='comma separated extra pids (e.g. WKWebView XPC children)')
    a = ap.parse_args()
    extra = [int(x) for x in a.extra.split(',') if x.strip().isdigit()]
    prev = snapshot()
    prev_ts = time.time()
    end = prev_ts + a.duration
    with open(a.out, 'a') as f:
        while time.time() < end:
            time.sleep(a.interval)
            cur = snapshot()
            now = time.time()
            dt = now - prev_ts
            pids = tree(cur, a.root)
            for ep in extra:
                if ep in cur and ep not in pids:
                    pids.append(ep)
            cpu = 0.0; rss = 0; per = []
            for pid in pids:
                c = cur.get(pid); p0 = prev.get(pid)
                if not c: continue
                d = c['time'] - (p0['time'] if p0 else 0)
                pct = max(0.0, d / dt * 100.0)
                cpu += pct; rss += c['rss']
                per.append({'pid': pid, 'cpu': round(pct, 2), 'rssMB': round(c['rss'] / 1024, 1), 'comm': os.path.basename(c['comm'])[:40]})
            rec = {'ts': int(now * 1000), 'root': a.root, 'pids': pids, 'cpuPercent': round(cpu, 2), 'rssMB': round(rss / 1024, 1), 'procs': per}
            f.write(json.dumps(rec) + '\n'); f.flush()
            prev = cur; prev_ts = now

if __name__ == '__main__':
    main()
