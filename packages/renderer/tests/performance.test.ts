import { describe, expect, it } from 'vitest';
import { AdaptiveFrameBudget, effectiveFpsFor, FRAME_LEVELS, isSuspendedState, MAX_FRAME_LEVEL } from '../src/performance/budget';

describe('绝对 CPU 预算自适应帧率（ADR-0016）', () => {
  it('fps 取宿主上限与级别上限的较小值', () => {
    expect(effectiveFpsFor(FRAME_LEVELS[0]!, 30)).toBe(30);
    expect(effectiveFpsFor(FRAME_LEVELS[0]!, 15)).toBe(15);
    expect(effectiveFpsFor(FRAME_LEVELS[1]!, 30)).toBe(24);
    expect(effectiveFpsFor(FRAME_LEVELS[3]!, 60)).toBe(15);
    expect(effectiveFpsFor(FRAME_LEVELS[0]!, 0)).toBe(0);
  });

  it('挂起判定覆盖 0fps 与页面不可见', () => {
    for (const reason of [0]) expect(isSuspendedState(reason, false)).toBe(true);
    expect(isSuspendedState(30, true)).toBe(true);
    expect(isSuspendedState(30, false)).toBe(false);
    expect(isSuspendedState(15, false)).toBe(false);
  });

  it('低于预算时保持 L0 满帧且不升级/降级', () => {
    const b = new AdaptiveFrameBudget({ budgetMsPerSec: 10, windowMs: 2000 });
    let lvl = b.current(30);
    for (let t = 0; t <= 20000; t += 33) {
      lvl = b.record(t, 0.1, 30); // 30fps * 0.1ms = 3 ms/s
    }
    expect(b.level).toBe(0);
    expect(lvl.fps).toBe(30);
    expect(lvl.clipDecode).toBe(true);
    expect(b.lastCostMsPerSec).toBeLessThan(5);
  });

  it('持续超过预算时逐级降帧，最终关闭动态片段解码（L4）', () => {
    const b = new AdaptiveFrameBudget({ budgetMsPerSec: 10, windowMs: 2000, minDowngradeDwellMs: 3000 });
    let t = 0;
    let lvl = b.current(30);
    // 每帧 1ms @30fps = 30 ms/s，远超预算
    while (b.level < MAX_FRAME_LEVEL && t < 60000) {
      lvl = b.record(t, 1.0, 30);
      t += 33;
    }
    expect(b.level).toBe(MAX_FRAME_LEVEL);
    expect(lvl.fps).toBe(15);
    expect(lvl.clipDecode).toBe(false);
  });

  it('降级后有迟滞，恢复低耗时需稳定 12s 才逐级回升', () => {
    const b = new AdaptiveFrameBudget({ budgetMsPerSec: 10, windowMs: 2000, minDowngradeDwellMs: 3000, minUpgradeDwellMs: 12000 });
    let t = 0;
    for (; t < 3000; t += 33) b.record(t, 1.0, 30);
    expect(b.level).toBeGreaterThanOrEqual(1);
    const afterDown = b.level;
    // 立刻改为低耗时：12s 内不应升级
    for (let k = 0; k < 10000; k += 33, t += 33) b.record(t, 0.05, 30);
    expect(b.level).toBe(afterDown);
    // 继续 20s 低耗时：逐步恢复至少一级
    for (let k = 0; k < 20000; k += 33, t += 33) b.record(t, 0.05, 30);
    expect(b.level).toBeLessThan(afterDown);
  });

  it('慢帧比例超阈值（合成/解码跟不上）时即使 JS 耗时很低也会降级', () => {
    const b = new AdaptiveFrameBudget({ budgetMsPerSec: 10, windowMs: 2000, minDowngradeDwellMs: 3000 });
    let t = 0;
    // 30fps 目标间隔 33ms；实际帧间隔 120ms（慢设备掉帧），但 JS 单帧只花 0.05ms
    while (b.level === 0 && t < 6000) {
      b.record(t, 0.05, 30, t === 0 ? undefined : 120);
      t += 120;
    }
    expect(b.level).toBeGreaterThanOrEqual(1);
    expect(b.lastSlowRatio).toBeGreaterThan(0.3);
  });

  it('帧间隔正常时不因抖动判定降级', () => {
    const b = new AdaptiveFrameBudget({ budgetMsPerSec: 10, windowMs: 2000, minDowngradeDwellMs: 3000 });
    for (let t = 0; t <= 10000; t += 33) b.record(t, 0.05, 30, t === 0 ? undefined : 33);
    expect(b.level).toBe(0);
    expect(b.lastSlowRatio).toBe(0);
  });

  it('allowClipDecode=false 时所有级别都只显示静态 poster', () => {
    const b = new AdaptiveFrameBudget({ allowClipDecode: false });
    expect(b.current(30).clipDecode).toBe(false);
    expect(b.current(30).fps).toBe(30);
  });
});
