import { describe, expect, it } from 'vitest';
import { collectAssetPaths, collectDynamicAssetPaths, validateCharacterPack } from '../src/character/pack';
import { expressionFor, resolveLayerVisual, resolveStateVisual, resolveVisualState } from '../src/character/expression';
import { createSpringState, kickSpring, sheetFrameAt, springTargetDeg, stepSpring } from '../src/character/physics';
import type { Pose } from '../src/types';

function manifestV2(overrides: Record<string, unknown> = {}) {
  return {
    format: 'aijiang-character',
    formatVersion: 2,
    id: 'demo-live',
    name: '演示动态角色',
    version: '0.1.0',
    license: 'CC0-1.0',
    canvas: { width: 600, height: 800 },
    anchor: { x: 0.5, y: 0.98 },
    layers: [
      { id: 'body', z: 10, src: 'layers/body.png', motion: { breathe: 0.5, sway: 0.3 } },
      {
        id: 'eyes',
        z: 20,
        variants: { open: 'layers/eyes-open.png', closed: 'layers/eyes-closed.png' },
        defaultVariant: 'open',
        motion: { breathe: 0.9, sway: 0.7 },
      },
      { id: 'eye-close', z: 21, src: 'layers/eye-close.png', opacity: 0, motion: { breathe: 0.9, sway: 0.7 } },
      {
        id: 'hair',
        z: 30,
        src: 'layers/hair.png',
        motion: { breathe: 0.9, sway: 0.7 },
        pivot: { x: 0.5, y: 0.1 },
        spring: { stiffness: 12, damping: 2.4, gainDeg: 1.4, drive: 'sway', kick: 36 },
      },
    ],
    motions: {
      breathing: { cycleMs: 4200, translateYPx: 4, scaleY: 0.008 },
      sway: { cycleMs: 5200, translateXPx: 3, rotateDeg: 0.8 },
      blink: { minIntervalMs: 2400, maxIntervalMs: 5200, durationMs: 130, doubleChance: 0.2 },
      click: { durationMs: 700, hopPx: 16, squash: 0.05, cooldownMs: 350 },
    },
    dynamic: {
      version: 1,
      thumb: 'thumb.webp',
      priority: 90,
      blinkExpression: 'blink',
      defaultExpression: 'normal',
      expressions: {
        normal: { layers: {} },
        blink: { layers: { eyes: { opacity: 0 }, 'eye-close': { opacity: 1 } } },
        think: { layers: { eyes: { dy: -2, opacity: 0.8 } } },
        smile: { layers: { eyes: { variant: 'closed' } } },
      },
      clips: {
        idle: { type: 'image', src: 'clips/idle.webp' },
        wave: { type: 'sheet', sheet: 'clips/sheet.webp', frameWidth: 256, frameHeight: 288, columns: 8, rows: 9, row: 3, frames: 7, fps: 8, loop: true, box: { x: 0.1, y: 0.1, w: 0.8, h: 0.8 } },
      },
      states: {
        idle: { expression: 'normal' },
        thinking: { expression: 'think' },
        working: { clip: 'wave' },
        click: { expression: 'smile' },
      },
    },
    ...overrides,
  };
}

function pose(partial: Partial<Pose> = {}): Pose {
  return { breath: 0, sway: 0, hop: 0, squash: 0, clickActive: false, clickPhase: 0, ...partial };
}

describe('v2 dynamic character pack validation', () => {
  it('accepts a v2 pack with dynamic expressions, clips and states', () => {
    const pack = validateCharacterPack(manifestV2());
    expect(pack.formatVersion).toBe(2);
    expect(pack.dynamic?.priority).toBe(90);
    expect(pack.dynamic?.blinkExpression).toBe('blink');
    expect(pack.dynamic?.clips?.wave?.row).toBe(3);
    expect(pack.dynamic?.clips?.idle?.box).toEqual({ x: 0, y: 0, w: 1, h: 1 });
    expect(pack.layers.find((l) => l.id === 'hair')?.spring?.stiffness).toBe(12);
    expect(pack.layers.find((l) => l.id === 'eye-close')?.opacity).toBe(0);
  });

  it('includes dynamic clip and thumbnail assets in collected paths', () => {
    const pack = validateCharacterPack(manifestV2());
    const assets = collectAssetPaths(pack);
    expect(assets).toContain('clips/idle.webp');
    expect(assets).toContain('clips/sheet.webp');
    expect(assets).toContain('thumb.webp');
    expect(collectDynamicAssetPaths(pack)).toEqual(['thumb.webp', 'clips/idle.webp', 'clips/sheet.webp']);
  });

  it('rejects dynamic extension on formatVersion 1', () => {
    expect(() => validateCharacterPack(manifestV2({ formatVersion: 1 }))).toThrow(/formatVersion 2/);
  });

  it('rejects expressions referencing unknown layers or invalid variants', () => {
    const m = manifestV2() as any;
    m.dynamic.expressions.think.layers.ghost = { opacity: 1 };
    expect(() => validateCharacterPack(m)).toThrow(/不存在的图层/);
    const m2 = manifestV2() as any;
    m2.dynamic.expressions.think.layers.body = { variant: 'closed' };
    expect(() => validateCharacterPack(m2)).toThrow(/variant/);
    const m3 = manifestV2() as any;
    m3.dynamic.expressions.smile.layers.eyes.variant = 'nope';
    expect(() => validateCharacterPack(m3)).toThrow(/变体/);
  });

  it('rejects dangling state / blink / default expression references', () => {
    const m = manifestV2() as any;
    m.dynamic.states.thinking = { expression: 'missing' };
    expect(() => validateCharacterPack(m)).toThrow(/未定义/);
    const m2 = manifestV2() as any;
    m2.dynamic.states.working = { clip: 'missing' };
    expect(() => validateCharacterPack(m2)).toThrow(/未定义/);
    const m3 = manifestV2() as any;
    m3.dynamic.blinkExpression = 'missing';
    expect(() => validateCharacterPack(m3)).toThrow(/blinkExpression/);
    const m4 = manifestV2() as any;
    m4.dynamic.states.sunbathing = { expression: 'normal' };
    expect(() => validateCharacterPack(m4)).toThrow(/状态名/);
  });

  it('rejects invalid clips and path traversal in dynamic assets', () => {
    const m = manifestV2() as any;
    m.dynamic.clips.wave.row = 99;
    expect(() => validateCharacterPack(m)).toThrow();
    const m2 = manifestV2() as any;
    m2.dynamic.clips.bad = { type: 'image', src: '../secret.webp' };
    expect(() => validateCharacterPack(m2)).toThrow(/相对路径/);
    const m3 = manifestV2() as any;
    m3.dynamic.thumb = 'https://example.com/t.webp';
    expect(() => validateCharacterPack(m3)).toThrow(/相对路径/);
    const m4 = manifestV2() as any;
    m4.dynamic.clips.wave.box = { x: 0.5, y: 0, w: 0.8, h: 1 };
    expect(() => validateCharacterPack(m4)).toThrow(/超出画布/);
  });
});

describe('visual state resolution', () => {
  it('prioritizes click > agent > activity > pomodoro > idle', () => {
    expect(resolveVisualState({ clickActive: true, agentState: 'error', activityId: 'sleep' })).toBe('click');
    expect(resolveVisualState({ agentState: 'thinking', activityId: 'reading' })).toBe('thinking');
    expect(resolveVisualState({ agentState: 'running_tool', activityId: 'tea' })).toBe('working');
    expect(resolveVisualState({ agentState: 'waiting_approval' })).toBe('waiting');
    expect(resolveVisualState({ agentState: 'done' })).toBe('done');
    expect(resolveVisualState({ agentState: 'error' })).toBe('error');
    expect(resolveVisualState({ agentState: 'idle', activityId: 'reading' })).toBe('reading');
    expect(resolveVisualState({ agentState: 'idle', activityId: 'tea' })).toBe('tea');
    expect(resolveVisualState({ agentState: 'idle', activityId: 'sleep' })).toBe('sleep');
    expect(resolveVisualState({ agentState: 'idle', activityId: 'idle', pomodoroPhase: 'focus' })).toBe('focus');
    expect(resolveVisualState({ agentState: 'idle', activityId: 'idle', pomodoroPhase: 'break' })).toBe('break');
    expect(resolveVisualState({ agentState: 'idle', activityId: 'idle' })).toBe('idle');
  });

  it('maps state to expression and overrides blink only outside sleep states', () => {
    const pack = validateCharacterPack(manifestV2());
    expect(resolveStateVisual(pack, 'idle', false)).toMatchObject({ expression: 'normal', clip: undefined });
    expect(resolveStateVisual(pack, 'thinking', false)).toMatchObject({ expression: 'think' });
    expect(resolveStateVisual(pack, 'thinking', true)).toMatchObject({ expression: 'blink' });
    expect(resolveStateVisual(pack, 'working', false)).toMatchObject({ expression: undefined, clip: 'wave' });
    expect(resolveStateVisual(pack, 'click', false)).toMatchObject({ expression: 'smile' });
    // 未在 states 声明的状态回退到 defaultExpression（眨眼时切 blinkExpression）
    expect(resolveStateVisual(pack, 'sleep', false)).toMatchObject({ expression: 'normal' });
    // 没有状态（默认）应使用 defaultExpression；sleep 状态不叠加 blink
    const pack2 = validateCharacterPack(
      manifestV2({
        dynamic: {
          version: 1,
          blinkExpression: 'blink',
          defaultExpression: 'normal',
          expressions: { normal: { layers: {} }, blink: { layers: {} } },
          states: { sleep: { expression: 'normal' } },
        },
      }),
    );
    expect(resolveStateVisual(pack2, 'sleep', true).expression).toBe('normal');
    expect(resolveStateVisual(pack2, 'idle', true).expression).toBe('blink');
  });

  it('resolves per-layer expression overrides with layer defaults', () => {
    const pack = validateCharacterPack(manifestV2());
    const eyes = pack.layers.find((l) => l.id === 'eyes')!;
    const close = pack.layers.find((l) => l.id === 'eye-close')!;
    const blink = expressionFor(pack, 'blink');
    expect(resolveLayerVisual(eyes, blink)).toMatchObject({ opacity: 0 });
    expect(resolveLayerVisual(close, blink)).toMatchObject({ opacity: 1 });
    expect(resolveLayerVisual(close, undefined)).toMatchObject({ opacity: 0 });
    expect(resolveLayerVisual(eyes, expressionFor(pack, 'think'))).toMatchObject({ opacity: 0.8, dy: -2, dx: 0, scaleX: 1 });
    expect(resolveLayerVisual(eyes, expressionFor(pack, 'smile')).variant).toBe('closed');
  });
});

describe('spring physics and sprite frames', () => {
  const spec = { stiffness: 16, damping: 2.6, gainDeg: 1.5, drive: 'sway' as const, kick: 36 };

  it('drives spring target from sway or breath phase', () => {
    expect(springTargetDeg(spec, pose({ sway: 1 }))).toBeCloseTo(1.5);
    expect(springTargetDeg({ ...spec, drive: 'breath' }, pose({ breath: 0.5, sway: 1 }))).toBeCloseTo(0.75);
  });

  it('converges toward target without exploding and stays bounded', () => {
    const s = createSpringState();
    for (let i = 0; i < 300; i++) stepSpring(s, 1000 / 30, 1.5, spec);
    expect(s.angleDeg).toBeGreaterThan(1.35);
    expect(s.angleDeg).toBeLessThan(1.65);
    expect(Math.abs(s.velocity)).toBeLessThan(0.2);
    const s2 = createSpringState();
    for (let i = 0; i < 120; i++) stepSpring(s2, 1000 / 30, 0, spec);
    expect(s2.angleDeg).toBeCloseTo(0, 1);
  });

  it('click kick injects velocity and settles back', () => {
    const s = createSpringState();
    kickSpring(s, -spec.kick);
    stepSpring(s, 1000 / 30, 0, spec);
    expect(s.angleDeg).toBeLessThan(0);
    for (let i = 0; i < 240; i++) stepSpring(s, 1000 / 30, 0, spec);
    expect(Math.abs(s.angleDeg)).toBeLessThan(0.05);
  });

  it('ignores zero/negative dt and handles large dt safely', () => {
    const s = createSpringState();
    stepSpring(s, 0, 2, spec);
    stepSpring(s, -10, 2, spec);
    expect(s.angleDeg).toBe(0);
    for (let i = 0; i < 20; i++) stepSpring(s, 5000, 2, spec);
    expect(Number.isFinite(s.angleDeg)).toBe(true);
    expect(Math.abs(s.angleDeg)).toBeLessThanOrEqual(spec.gainDeg * 4 + 6 + 1e-6);
  });

  it('computes looping sprite sheet frames from elapsed time', () => {
    const sheet = { type: 'sheet' as const, sheet: 's.webp', frameWidth: 256, frameHeight: 288, columns: 8, rows: 9, row: 3, frames: 7, fps: 10, loop: true };
    expect(sheetFrameAt(sheet, 0)).toEqual({ frame: 0, col: 0, row: 3 });
    expect(sheetFrameAt(sheet, 450)).toEqual({ frame: 4, col: 4, row: 3 });
    expect(sheetFrameAt(sheet, 1700)).toEqual({ frame: 3, col: 3, row: 3 });
    const once = { ...sheet, loop: false, frames: 5, fps: 10 };
    expect(sheetFrameAt(once, 100).frame).toBe(1);
    expect(sheetFrameAt(once, 99999).frame).toBe(4);
  });
});
