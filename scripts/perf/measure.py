#!/usr/bin/env python3
"""外部性能采样器（v0.1）：启动舞台进程，按固定预热/采样窗口统计进程树 + WebKit XPC 的 CPU%（cputime 差分，100%=1 核）
与 RSS 之和，并解析宿主 stats JSONL 中的 fps/状态。可选时间线信号用于状态切换场景。

用法：
  python3 scripts/perf/measure.py --label css30 --warmup 5 --duration 60 --interval 3 \
    --stats build/perf/css30-app.jsonl --out build/perf/css30-metrics.json \
    --timeline "15:USR2,30:USR2" -- <app 可执行文件及参数（不含 --stats）>
"""
import argparse, json, os, signal, subprocess, sys, time, statistics

def parse_time(t):
    t = t.strip()
    days = 0
    if '-' in t:
        d, t = t.split('-', 1)
        days = int(d)
    sec = 0.0
    for p in t.split(':'):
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
    if root not in procs:
        return []
    res = [root]
    changed = True
    while changed:
        changed = False
        for pid, p in procs.items():
            if p['ppid'] in res and pid not in res:
                res.append(pid); changed = True
    return res

def webkit_pids(procs):
    # 计入 WebKit XPC 与视频解码辅助 XPC（HEVC alpha 由 VTDecoderXPCService 解码，需计入本应用开销）
    return {pid for pid, p in procs.items()
            if 'com.apple.WebKit' in p['comm'] or 'VTDecoderXPCService' in p['comm']}

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--label', required=True)
    ap.add_argument('--warmup', type=float, default=5.0)
    ap.add_argument('--duration', type=float, default=60.0)
    ap.add_argument('--interval', type=float, default=3.0)
    ap.add_argument('--stats', default='', help='宿主 stats JSONL 路径；省略时由 --out 派生')
    ap.add_argument('--out', required=True)
    ap.add_argument('--app-log', default='')
    ap.add_argument('--timeline', default='', help='t:USR1,t2:USR2 相对采样开始（秒）')
    ap.add_argument('cmd', nargs=argparse.REMAINDER)
    a = ap.parse_args()
    cmd = a.cmd[1:] if a.cmd and a.cmd[0] == '--' else a.cmd
    if not cmd:
        print('missing app command', file=sys.stderr); sys.exit(2)
    if not a.stats:
        a.stats = a.out.replace('-metrics.json', '-app.jsonl')
    cmd = cmd + ['--stats', a.stats]
    for p in (a.stats, a.out):
        os.makedirs(os.path.dirname(os.path.abspath(p)), exist_ok=True)
        if os.path.exists(p): os.remove(p)
    events = []
    for item in a.timeline.split(','):
        item = item.strip()
        if not item: continue
        t, sig = item.split(':')
        events.append((float(t), sig.upper()))
    events.sort()

    before = snapshot()
    before_wk = webkit_pids(before)
    logf = open(a.app_log, 'a') if a.app_log else subprocess.DEVNULL
    proc = subprocess.Popen(cmd, stdout=logf, stderr=logf)
    root = proc.pid
    t_launch = time.time()
    time.sleep(a.warmup)
    extra = set()
    cur = snapshot()
    extra |= (webkit_pids(cur) - before_wk)
    prev = cur; prev_ts = time.time()
    t_start = prev_ts
    samples = []
    end = t_start + a.duration
    next_ev = 0
    while True:
        now = time.time()
        # timeline events
        while next_ev < len(events) and now - t_start >= events[next_ev][0]:
            t, sig = events[next_ev]
            try:
                os.kill(root, getattr(signal, 'SIG' + sig))
            except ProcessLookupError:
                pass
            next_ev += 1
        if now >= end:
            break
        step = min(a.interval, end - now)
        time.sleep(step)
        cur = snapshot()
        now = time.time()
        dt = now - prev_ts
        # 动态纳入新出现的 WebKit XPC 进程
        extra |= (webkit_pids(cur) - before_wk)
        pids = tree(cur, root)
        for ep in list(extra):
            if ep in cur:
                if ep not in pids: pids.append(ep)
            else:
                extra.discard(ep)
        cpu = 0.0; rss = 0; per = []
        for pid in pids:
            c = cur.get(pid); p0 = prev.get(pid)
            if not c: continue
            d = c['time'] - (p0['time'] if p0 else 0)
            pct = max(0.0, d / dt * 100.0)
            cpu += pct; rss += c['rss']
            per.append({'pid': pid, 'cpu': round(pct, 2), 'rssMB': round(c['rss'] / 1024, 1), 'comm': os.path.basename(c['comm'])[:48]})
        samples.append({'ts': int(now * 1000), 'elapsed': round(now - t_start, 2), 'cpuPercent': round(cpu, 2),
                        'rssMB': round(rss / 1024, 1), 'pids': pids, 'procs': per})
        prev = cur; prev_ts = now
    t_end = time.time()
    # graceful quit via SIGTERM
    try:
        os.kill(root, signal.SIGTERM)
    except ProcessLookupError:
        pass
    try:
        proc.wait(timeout=8)
    except subprocess.TimeoutExpired:
        proc.kill(); proc.wait()

    # 解析 stats fps
    fps_rows = []
    state_rows = []
    events_rows = []
    if os.path.exists(a.stats):
        for line in open(a.stats, encoding='utf-8', errors='replace'):
            try: d = json.loads(line)
            except Exception: continue
            ts = d.get('t', 0) / 1000.0
            if d.get('kind') == 'fps' and t_start <= ts <= t_end:
                fps_rows.append(d)
            elif d.get('kind') == 'sample' and t_start <= ts <= t_end:
                state_rows.append(d)
            elif d.get('kind') == 'event':
                events_rows.append(d)
    fps_vals = [r['fps'] for r in fps_rows]
    cpu_vals = [s['cpuPercent'] for s in samples]
    rss_vals = [s['rssMB'] for s in samples]
    summary = {
        'label': a.label,
        'argv': cmd,
        'warmupSec': a.warmup,
        'durationSec': a.duration,
        'intervalSec': a.interval,
        'sampledSec': round(t_end - t_start, 1),
        'samples': len(samples),
        'cpuMean': round(statistics.mean(cpu_vals), 2) if cpu_vals else None,
        'cpuMax': max(cpu_vals) if cpu_vals else None,
        'cpuMin': min(cpu_vals) if cpu_vals else None,
        'rssMeanMB': round(statistics.mean(rss_vals), 1) if rss_vals else None,
        'rssMaxMB': max(rss_vals) if rss_vals else None,
        'rssMinMB': min(rss_vals) if rss_vals else None,
        'fpsCount': len(fps_vals),
        'fpsMean': round(statistics.mean(fps_vals), 1) if fps_vals else None,
        'fpsMin': min(fps_vals) if fps_vals else None,
        'fpsMax': max(fps_vals) if fps_vals else None,
        'targetFps': sorted(set(r.get('targetFps') for r in fps_rows)),
        'reasons': sorted(set(r.get('reason') for r in fps_rows)),
        'renderers': sorted(set(r.get('renderer') for r in fps_rows)),
        'visibleFlags': sorted(set(not r.get('occluded', False) for r in fps_rows)),
        'statesSeen': sorted(set((r.get('reason'), r.get('targetFps')) for r in state_rows)),
        'perProcessLast': samples[-1]['procs'] if samples else [],
        'events': [e.get('event') for e in events_rows if e.get('event') in ('state','pause','resume','disable','enable','simulate-lock','idle','occlusion','hit','click','bubble-shown','affection-levelup','affection-reset','video-started','video-paused','video-resumed','video-fallback','video-ready','quit','cleanup-done','renderer-error','ready')],
        'rawSamples': samples,
    }
    with open(a.out, 'w') as f:
        json.dump(summary, f, ensure_ascii=False, indent=2)
    brief = {k: v for k, v in summary.items() if k not in ('rawSamples', 'events', 'argv')}
    print(json.dumps(brief, ensure_ascii=False))

if __name__ == '__main__':
    main()
