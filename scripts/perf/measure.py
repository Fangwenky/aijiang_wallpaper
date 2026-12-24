#!/usr/bin/env python3
"""外部性能采样器（v0.3 迭代 4 绝对口径）：启动舞台进程，按固定预热/采样窗口统计进程树
（AijiangStage 宿主 + 子进程）+ 新增 WebKit XPC / 视频解码 XPC 的绝对 CPU 时间（ms/s，100% = 1000 ms/s）
与 RSS 之和，并解析宿主 stats JSONL 中的 fps/状态；另用 top 采样空闲唤醒率（IDLEW/s）与能量影响（POWER）。

指标口径（与设备性能无关）：
  - ms/s：进程树每秒消耗的 CPU 毫秒数（cputime 差分 / 墙钟时间 * 1000）
  - cpuMsPerFrame：ms/s ÷ 实测渲染 fps
  - cpuSecPerHour：ms/s × 3.6
  - wakeupsPerSec：IDLEW 增量 / 采样时长（进程树 + WebKit XPC）
  - energyPowerEnd：top POWER 列汇总（macOS 相对能耗影响，非物理功率）

用法：
  python3 scripts/perf/measure.py --label default --warmup 5 --duration 40 --interval 3 \
    --out build/perf/default.json --app-log build/perf/default.log \
    -- <app 可执行文件及参数（不含 --stats）>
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

def _top_num(s):
    return s.rstrip('+-')

def top_energy(pids):
    """读取指定 pid 的累计空闲唤醒数（IDLEW）与 POWER（top 相对能耗影响）。
    必须 -l 2：top 第一帧的 POWER 恒为 0，第二帧才是有效采样；IDLEW 可能带 +/- 后缀需剥离。"""
    pids = sorted(set(int(p) for p in pids if p))
    if not pids:
        return {}
    cmd = ['top', '-l', '2', '-stats', 'pid,idlew,wq,power']
    for p in pids:
        cmd += ['-pid', str(p)]
    try:
        out = subprocess.check_output(cmd, stderr=subprocess.DEVNULL, timeout=12).decode('utf-8', 'replace')
    except Exception:
        return {}
    res = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 4 and parts[0].isdigit():
            try:
                pid = int(parts[0])
                if pid in pids:
                    res[pid] = {'idlew': int(_top_num(parts[1])), 'wq': int(_top_num(parts[2])),
                                'power': float(_top_num(parts[3]))}
            except ValueError:
                continue
    return res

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
    ap.add_argument('--no-energy', action='store_true', help='跳过 top 能效/唤醒采样')
    ap.add_argument('cmd', nargs=argparse.REMAINDER)
    a = ap.parse_args()
    cmd = a.cmd[1:] if a.cmd and a.cmd[0] == '--' else a.cmd
    if not cmd:
        print('missing app command', file=sys.stderr); sys.exit(2)
    if not a.stats:
        if a.out.endswith('-metrics.json'):
            a.stats = a.out.replace('-metrics.json', '-app.jsonl')
        elif a.out.endswith('.json'):
            a.stats = a.out[:-5] + '-app.jsonl'
        else:
            a.stats = a.out + '-app.jsonl'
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
    time.sleep(a.warmup)
    extra = set()
    cur = snapshot()
    extra |= (webkit_pids(cur) - before_wk)
    prev = cur; prev_ts = time.time()
    t_start = prev_ts
    samples = []
    end = t_start + a.duration
    next_ev = 0
    def active_pids(cur):
        pids = tree(cur, root)
        for ep in list(extra):
            if ep in cur:
                if ep not in pids: pids.append(ep)
            else:
                extra.discard(ep)
        return pids
    # 采样起点能效快照（仅记录进程树 + WebKit XPC）
    start_pids = active_pids(cur)
    cur_at_start = cur
    energy0 = {} if a.no_energy else top_energy(start_pids)
    while True:
        now = time.time()
        while next_ev < len(events) and now - t_start >= events[next_ev][0]:
            t, sig = events[next_ev]
            try:
                os.kill(root, getattr(signal, 'SIG' + sig))
            except ProcessLookupError:
                pass
            next_ev += 1
        if now >= end:
            break
        remaining = end - now
        # 末尾不足 1s 的残差不再采样：ps cputime 精度 10ms，极短 dt 会放大成伪峰值
        if remaining < 1.0:
            break
        step = min(a.interval, remaining)
        time.sleep(step)
        cur = snapshot()
        now = time.time()
        dt = now - prev_ts
        extra |= (webkit_pids(cur) - before_wk)
        pids = active_pids(cur)
        cpu = 0.0; rss = 0; per = []
        for pid in pids:
            c = cur.get(pid); p0 = prev.get(pid)
            if not c: continue
            d = c['time'] - (p0['time'] if p0 else 0)
            pct = max(0.0, d / dt * 100.0)
            cpu += pct; rss += c['rss']
            per.append({'pid': pid, 'cpu': round(pct, 2), 'cpuMsPerSec': round(pct * 10.0, 1),
                        'rssMB': round(c['rss'] / 1024, 1), 'comm': os.path.basename(c['comm'])[:48]})
        samples.append({'ts': int(now * 1000), 'elapsed': round(now - t_start, 2),
                        'cpuPercent': round(cpu, 2), 'cpuMsPerSec': round(cpu * 10.0, 1),
                        'rssMB': round(rss / 1024, 1), 'pids': pids, 'procs': per})
        prev = cur; prev_ts = now
    t_end = time.time()
    # 终点的能效快照需在进程退出前读取
    end_cur = snapshot()
    end_pids = active_pids(end_cur)
    energy1 = {} if a.no_energy else top_energy(end_pids)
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
    cpu_pct_vals = [s['cpuPercent'] for s in samples]
    ms_vals = [s['cpuMsPerSec'] for s in samples]
    rss_vals = [s['rssMB'] for s in samples]
    elapsed = max(0.001, t_end - t_start)
    # 按进程汇总 ms/s 均值（跨采样窗口）
    by_comm = {}
    for s in samples:
        for p in s['procs']:
            key = p['comm']
            by_comm.setdefault(key, []).append(p['cpuMsPerSec'])
    per_proc_ms = sorted(
        [{'comm': k, 'msPerSecMean': round(statistics.mean(v), 1), 'msPerSecMax': round(max(v), 1),
          'sharePercent': 0.0} for k, v in by_comm.items()],
        key=lambda x: -x['msPerSecMean'])
    total_ms = statistics.mean(ms_vals) if ms_vals else 0.0
    if total_ms > 0:
        for row in per_proc_ms:
            row['sharePercent'] = round(row['msPerSecMean'] / total_ms * 100.0, 1)
    fps_mean = round(statistics.mean(fps_vals), 1) if fps_vals else None
    # 唤醒率与能耗：按 comm 聚合 IDLEW 增量
    wakeups = {}
    energy_power_start = 0.0
    energy_power_end = 0.0
    if not a.no_energy and energy0 and energy1:
        comm_by_pid = {pid: os.path.basename(p['comm'])[:48] for pid, p in end_cur.items()}
        comm_by_pid.update({pid: os.path.basename(p['comm'])[:48] for pid, p in cur_at_start.items()})
        for pid, e0 in energy0.items():
            e1 = energy1.get(pid)
            if not e1:
                continue
            key = comm_by_pid.get(pid, str(pid))
            wakeups.setdefault(key, 0)
            wakeups[key] += max(0, e1['idlew'] - e0['idlew'])
        energy_power_start = round(sum(e['power'] for e in energy0.values()), 1)
        energy_power_end = round(sum(e['power'] for e in energy1.values()), 1)
    wakeup_total = sum(wakeups.values())
    wakeup_rows = sorted([{'comm': k, 'wakeupsPerSec': round(v / elapsed, 1)} for k, v in wakeups.items()],
                         key=lambda x: -x['wakeupsPerSec'])
    summary = {
        'label': a.label,
        'argv': cmd,
        'warmupSec': a.warmup,
        'durationSec': a.duration,
        'intervalSec': a.interval,
        'sampledSec': round(elapsed, 1),
        'samples': len(samples),
        # 兼容旧字段（百分比口径，仅作对照；100% = 1 核）
        'cpuMean': round(statistics.mean(cpu_pct_vals), 2) if cpu_pct_vals else None,
        'cpuMax': max(cpu_pct_vals) if cpu_pct_vals else None,
        'cpuMin': min(cpu_pct_vals) if cpu_pct_vals else None,
        # 绝对口径（与设备无关）：ms/s、每小时 CPU 秒、每帧 CPU 毫秒
        'cpuMsPerSecMean': round(total_ms, 1) if ms_vals else None,
        'cpuMsPerSecMax': max(ms_vals) if ms_vals else None,
        'cpuMsPerSecMin': min(ms_vals) if ms_vals else None,
        'cpuSecPerHour': round(total_ms * 3.6, 1) if ms_vals else None,
        'cpuMsPerFrame': round(total_ms / fps_mean, 2) if (ms_vals and fps_mean and fps_mean > 0) else None,
        'perProcessMsPerSec': per_proc_ms,
        'wakeupsPerSec': round(wakeup_total / elapsed, 2) if wakeups else None,
        'wakeupsPerSecByProcess': wakeup_rows,
        'energyPowerStart': energy_power_start if energy0 else None,
        'energyPowerEnd': energy_power_end if energy1 else None,
        'energyPowerMean': round((energy_power_start + energy_power_end) / 2.0, 1) if energy1 else None,
        'rssMeanMB': round(statistics.mean(rss_vals), 1) if rss_vals else None,
        'rssMaxMB': max(rss_vals) if rss_vals else None,
        'rssMinMB': min(rss_vals) if rss_vals else None,
        'fpsCount': len(fps_vals),
        'fpsMean': fps_mean,
        'fpsMin': min(fps_vals) if fps_vals else None,
        'fpsMax': max(fps_vals) if fps_vals else None,
        'targetFps': sorted(set(r.get('targetFps') for r in fps_rows)),
        'effectiveFps': sorted(set(r.get('effectiveFps', r.get('rendererEffectiveFps')) for r in fps_rows)),
        'rendererDrivers': sorted(set(r.get('rendererDriver') for r in fps_rows if r.get('rendererDriver') is not None)),
        'rendererLevels': sorted(set(r.get('rendererLevel') for r in fps_rows if r.get('rendererLevel') is not None)),
        'rendererWorkMs': sorted(set(r.get('rendererWorkMs') for r in fps_rows if r.get('rendererWorkMs') is not None)),
        'rendererClipDecode': sorted(set(r.get('rendererClipDecode') for r in fps_rows if r.get('rendererClipDecode') is not None)),
        'reasons': sorted(set(r.get('reason') for r in fps_rows)),
        'renderers': sorted(set(r.get('renderer') for r in fps_rows)),
        'visibleFlags': sorted(set(not r.get('occluded', False) for r in fps_rows)),
        'statesSeen': sorted(set((r.get('reason'), r.get('targetFps')) for r in state_rows)),
        'perProcessLast': samples[-1]['procs'] if samples else [],
        'events': [e.get('event') for e in events_rows if e.get('event') in ('state','pause','resume','disable','enable','simulate-lock','idle','occlusion','hit','click','bubble-shown','affection-levelup','affection-reset','video-started','video-paused','video-resumed','video-fallback','video-ready','quit','cleanup-done','renderer-error','ready','scene-quality-changed','suspended','resumed')],
        'rawSamples': samples,
    }
    with open(a.out, 'w') as f:
        json.dump(summary, f, ensure_ascii=False, indent=2)
    brief = {k: v for k, v in summary.items() if k not in ('rawSamples', 'events', 'argv')}
    print(json.dumps(brief, ensure_ascii=False))

if __name__ == '__main__':
    main()
