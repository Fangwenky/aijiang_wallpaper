import { describe, expect, it } from 'vitest';
import { BlinkController, computeLayerTransform, computePose } from '../src/character/motion';
import type { CharacterLayer, MotionSpec } from '../src/types';

const motions: MotionSpec = {
  breathing: { cycleMs: 4000, translateYPx: 4, scaleY: 0.01 },
  sway: { cycleMs: 6000, translateXPx: 3, rotateDeg: 1 },
  blink: { minIntervalMs: 1000, maxIntervalMs: 1000, durationMs: 120, doubleChance: 0 },
  click: { durationMs: 600, hopPx: 16, squash: 0.05, cooldownMs: 400 },
};

describe('computePose', () => {
  it('breath/sway are periodic sine waves', () => {
    const p0 = computePose(0, -1, motions.click, motions);
    expect(p0.breath).toBeCloseTo(0);
    expect(p0.sway).toBeCloseTo(0);
    const p1 = computePose(1000, -1, motions.click, motions);
    expect(p1.breath).toBeCloseTo(1);
    const p2 = computePose(2000, -1, motions.click, motions);
    expect(p2.breath).toBeCloseTo(0);
    const p3 = computePose(3000, -1, motions.click, motions);
    expect(p3.breath).toBeCloseTo(-1);
  });

  it('click hop peaks at mid-duration and returns to zero', () => {
    const mid = computePose(300, 0, motions.click, motions);
    expect(mid.clickActive).toBe(true);
    expect(mid.hop).toBeCloseTo(16);
    expect(mid.squash).toBeCloseTo(0.05);
    const end = computePose(600, 0, motions.click, motions);
    expect(end.clickActive).toBe(false);
    expect(end.hop).toBe(0);
    const before = computePose(500, 600, motions.click, motions);
    expect(before.clickActive).toBe(false);
  });
});

describe('BlinkController', () => {
  it('single blink closes for duration then reopens', () => {
    const b = new BlinkController(motions.blink, () => 0.5);
    expect(b.tick(999)).toBe(false);
    expect(b.tick(1000)).toBe(true);
    expect(b.tick(1119)).toBe(true);
    expect(b.tick(1120)).toBe(false);
    expect(b.tick(2119)).toBe(false);
    expect(b.tick(2120)).toBe(true);
  });

  it('double blink performs a second close shortly after the first', () => {
    const spec = { ...motions.blink, doubleChance: 1 };
    const b = new BlinkController(spec, () => 0.1);
    expect(b.tick(1000)).toBe(true);
    expect(b.tick(1120)).toBe(false);
    // second blink scheduled 90ms later
    expect(b.tick(1209)).toBe(false);
    expect(b.tick(1210)).toBe(true);
    expect(b.tick(1330)).toBe(false);
  });
});

describe('computeLayerTransform', () => {
  const layer: CharacterLayer = { id: 'hair', z: 10, src: 'layers/a.png', motion: { breathe: 1, sway: 0.5 } };
  it('maps pose to scaled layer transform', () => {
    const pose = { breath: 1, sway: 1, hop: 10, squash: 0, clickActive: false, clickPhase: 0 };
    const tr = computeLayerTransform(layer, pose, motions, 0.5);
    expect(tr.tx).toBeCloseTo(1.5 * 0.5);
    expect(tr.ty).toBeCloseTo(-4 * 0.5);
    expect(tr.rotDeg).toBeCloseTo(0.5);
    expect(tr.scaleY).toBeCloseTo(1.01);
  });
});
