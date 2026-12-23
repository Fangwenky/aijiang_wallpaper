import type { ClipSpec, LayerSpring, Pose } from '../types';

export interface SpringState {
  angleDeg: number;
  velocity: number;
}

export function createSpringState(): SpringState {
  return { angleDeg: 0, velocity: 0 };
}

/** 弹簧静止目标角度：由待机相位驱动。 */
export function springTargetDeg(spec: LayerSpring, pose: Pose): number {
  const drive = spec.drive === 'breath' ? pose.breath : pose.sway;
  return drive * spec.gainDeg;
}

/** 给弹簧注入瞬时角速度（如点击冲击）。 */
export function kickSpring(state: SpringState, velocityDelta: number): void {
  state.velocity += velocityDelta;
}

/**
 * 半隐式欧拉积分一步阻尼弹簧（内部按 ≤16ms 子步保证稳定）。
 * 时间单位：dtMs 毫秒；角度/角速度单位：度、度每秒。
 */
export function stepSpring(state: SpringState, dtMs: number, targetDeg: number, spec: LayerSpring): void {
  const dt = Math.max(0, Math.min(0.08, dtMs / 1000));
  if (dt <= 0) return;
  const steps = Math.max(1, Math.ceil(dt / 0.016));
  const h = dt / steps;
  for (let i = 0; i < steps; i++) {
    const accel = spec.stiffness * (targetDeg - state.angleDeg) - spec.damping * state.velocity;
    state.velocity += accel * h;
    state.angleDeg += state.velocity * h;
  }
  const limit = spec.gainDeg * 4 + 6;
  if (state.angleDeg > limit) {
    state.angleDeg = limit;
    state.velocity = 0;
  } else if (state.angleDeg < -limit) {
    state.angleDeg = -limit;
    state.velocity = 0;
  }
}

export function resetSpring(state: SpringState): void {
  state.angleDeg = 0;
  state.velocity = 0;
}

export interface SheetFrame {
  frame: number;
  col: number;
  row: number;
}

/** 精灵表片段在 elapsedMs 时的帧号与行列（供 CSS 背景定位）。 */
export function sheetFrameAt(clip: ClipSpec, elapsedMs: number): SheetFrame {
  const frames = Math.max(1, Math.floor(clip.frames ?? 1));
  const fps = clip.fps ?? 6;
  const raw = Math.floor(Math.max(0, elapsedMs) * fps / 1000);
  const frame = clip.loop === false ? Math.min(frames - 1, raw) : raw % frames;
  const columns = Math.max(1, Math.floor(clip.columns ?? 1));
  return { frame, col: frame % columns, row: clip.row ?? 0 };
}
