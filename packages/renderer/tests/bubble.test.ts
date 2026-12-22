import { describe, expect, it } from 'vitest';
import { BUILTIN_DIALOGUE, mergeBubbleOptions, validateDialoguePack } from '../src/bubble/dialogue';
import { BubbleScheduler, type BubbleContext } from '../src/bubble/scheduler';
import type { HostState } from '../src/types';

const ctx = (over: Partial<BubbleContext> = {}): BubbleContext => ({
  reason: 'standby', targetFps: 30, idle: false, battery: false, hour: 12, ...over,
});
const host = (over: Partial<HostState> = {}): HostState => ({
  targetFps: 30, reason: 'standby', paused: false, locked: false, idle: false, occluded: false, battery: false, disabled: false, ...over,
});
const pack = validateDialoguePack({
  format: 'aijiang-dialogue',
  version: 1,
  lines: {
    standby: ['A', 'B'],
    night: ['N1', 'N2'],
    idle: ['I1'],
    battery: ['BAT'],
    click: ['C1', 'C2'],
    levelup: ['升级到 {level}'],
  },
  options: { minIntervalSec: 2, maxIntervalSec: 2, cooldownSec: 1, durationMs: 3000, clickCooldownSec: 2 },
});

describe('dialogue pack validation', () => {
  it('accepts builtin pack', () => {
    const p = validateDialoguePack(BUILTIN_DIALOGUE);
    expect(p.lines.standby!.length).toBeGreaterThan(0);
    expect(p.lines.levelup![0]).toContain('{level}');
  });

  it('rejects invalid format, unknown category, empty or overlong lines', () => {
    expect(() => validateDialoguePack({ format: 'wrong', version: 1, lines: { standby: ['x'] } })).toThrow();
    expect(() => validateDialoguePack({ format: 'aijiang-dialogue', version: 1, lines: { unknown: ['x'] } })).toThrow();
    expect(() => validateDialoguePack({ format: 'aijiang-dialogue', version: 1, lines: { standby: [] } })).toThrow();
    expect(() => validateDialoguePack({ format: 'aijiang-dialogue', version: 1, lines: { standby: ['x'.repeat(200)] } })).toThrow();
  });

  it('merges options: host > pack > defaults and clamps', () => {
    const merged = mergeBubbleOptions({ maxIntervalSec: 5 }, { minIntervalSec: 9, maxIntervalSec: 90, cooldownSec: 3 });
    expect(merged.minIntervalSec).toBe(9);
    expect(merged.maxIntervalSec).toBe(9); // max 被提升到 min，避免 min>max
    const clamped = mergeBubbleOptions({ enabled: false, durationMs: 999999, cooldownSec: -1 });
    expect(clamped.enabled).toBe(false);
    expect(clamped.durationMs).toBe(20000);
    expect(clamped.cooldownSec).toBe(0);
  });
});

describe('BubbleScheduler', () => {
  it('speaks occasionally respecting interval and cooldown', () => {
    const s = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 2, maxIntervalSec: 2, cooldownSec: 1 }), () => 0);
    s.start(0);
    expect(s.maybeOccasional(1999, ctx())).toBeNull();
    const d1 = s.maybeOccasional(2000, ctx());
    expect(d1).not.toBeNull();
    expect(d1!.trigger).toBe('occasional');
    expect(d1!.category).toBe('standby');
    // next scheduled at 4000; but cooldown only 1s so allowed
    const d2 = s.maybeOccasional(4000, ctx());
    expect(d2).not.toBeNull();
    expect(d2!.text).not.toBe(d1!.text); // avoids immediate repeat
  });

  it('chooses night / battery / idle categories by state and time', () => {
    const s = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 1, maxIntervalSec: 1, cooldownSec: 0 }), () => 0);
    s.start(0);
    expect(s.maybeOccasional(1000, ctx({ hour: 23 }))!.category).toBe('night');
    const s2 = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 1, maxIntervalSec: 1, cooldownSec: 0 }), () => 0);
    s2.start(0);
    expect(s2.maybeOccasional(1000, ctx({ reason: 'battery', battery: true }))!.category).toBe('battery');
  });

  it('does not speak while 0fps/locked/idle and re-arms after returning active', () => {
    const s = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 1, maxIntervalSec: 1, cooldownSec: 0 }), () => 0);
    s.start(0);
    expect(s.maybeOccasional(5000, ctx({ reason: 'locked', targetFps: 0 }))).toBeNull();
    expect(s.maybeOccasional(6000, ctx())).toBeNull(); // re-armed instead of immediate burst
    expect(s.maybeOccasional(6999, ctx())).toBeNull();
    expect(s.maybeOccasional(7000, ctx())).not.toBeNull();
  });

  it('idle state transition yields one idle line', () => {
    const s = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 5, maxIntervalSec: 5, cooldownSec: 0 }), () => 0);
    s.start(0);
    const d = s.onStateChange(1000, host(), host({ idle: true, targetFps: 0, reason: 'idle' }), ctx({ idle: true, targetFps: 0, reason: 'idle' }));
    expect(d?.category).toBe('idle');
    const d2 = s.onStateChange(2000, host({ idle: true, targetFps: 0 }), host({ idle: true, targetFps: 0 }), ctx());
    expect(d2).toBeNull();
  });

  it('click lines respect click cooldown and bubble enabled switch', () => {
    const s = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 30, maxIntervalSec: 30, cooldownSec: 0, clickCooldownSec: 2 }), () => 0);
    s.start(0);
    expect(s.onClick(1000, ctx())?.category).toBe('click');
    expect(s.onClick(1500, ctx())).toBeNull();
    expect(s.onClick(3000, ctx())?.category).toBe('click');
    const off = new BubbleScheduler(pack, mergeBubbleOptions({ enabled: false }), () => 0);
    expect(off.onClick(1000, ctx())).toBeNull();
    expect(off.onLevelUp(1000, 2)).toBeNull();
  });

  it('level-up bypasses cooldown and interpolates level', () => {
    const s = new BubbleScheduler(pack, mergeBubbleOptions({ minIntervalSec: 30, maxIntervalSec: 30, cooldownSec: 30 }), () => 0);
    s.start(0);
    expect(s.onClick(1000, ctx())).not.toBeNull();
    const up = s.onLevelUp(1100, 3);
    expect(up).not.toBeNull();
    expect(up!.trigger).toBe('levelup');
    expect(up!.text).toBe('升级到 3');
  });
});
