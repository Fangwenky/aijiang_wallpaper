import type { CharacterLayer, FrameState, MotionSpec, Pose } from '../types';

export interface ClickSpecLike {
  durationMs: number;
  hopPx: number;
  squash: number;
}

/** 计算某一时刻的参数姿态（纯函数，便于单测与跨后端复用）。 */
export function computePose(tMs: number, clickStartMs: number, clickSpec: ClickSpecLike, motions: MotionSpec): Pose {
  const breath = Math.sin((2 * Math.PI * tMs) / motions.breathing.cycleMs);
  const sway = Math.sin((2 * Math.PI * tMs) / motions.sway.cycleMs);
  let hop = 0;
  let squash = 0;
  let clickActive = false;
  let clickPhase = 0;
  if (clickStartMs >= 0) {
    const p = (tMs - clickStartMs) / clickSpec.durationMs;
    if (p >= 0 && p < 1) {
      clickActive = true;
      clickPhase = p;
      const arc = Math.sin(Math.PI * p);
      hop = arc * clickSpec.hopPx;
      squash = arc * clickSpec.squash;
    }
  }
  return { breath, sway, hop, squash, clickActive, clickPhase };
}

/** 眨眼调度器：按时间区间随机眨眼，可配置概率双眨，支持确定性 RNG 以供测试。 */
export class BlinkController {
  private nextAtMs: number;
  private closedUntilMs = 0;
  private closed = false;
  private remaining = 1;

  constructor(private readonly spec: MotionSpec['blink'], private readonly rng: () => number = Math.random) {
    this.remaining = this.pickCount();
    this.nextAtMs = this.randomInterval();
  }

  private pickCount(): number {
    return this.rng() < this.spec.doubleChance ? 2 : 1;
  }

  private randomInterval(): number {
    return this.spec.minIntervalMs + this.rng() * (this.spec.maxIntervalMs - this.spec.minIntervalMs);
  }

  /** 推进到 tMs，返回当前是否闭眼。 */
  tick(tMs: number): boolean {
    if (!this.closed && tMs >= this.nextAtMs) {
      this.closed = true;
      this.closedUntilMs = tMs + this.spec.durationMs;
    }
    if (this.closed && tMs >= this.closedUntilMs) {
      this.closed = false;
      this.remaining -= 1;
      if (this.remaining > 0) {
        // 双眨的第二下，间隔很短
        this.nextAtMs = tMs + 90;
      } else {
        this.remaining = this.pickCount();
        this.nextAtMs = tMs + this.randomInterval();
      }
    }
    return this.closed;
  }

  reset(tMs: number): void {
    this.closed = false;
    this.closedUntilMs = 0;
    this.remaining = this.pickCount();
    this.nextAtMs = tMs + this.randomInterval();
  }
}

export interface LayerTransform {
  /** CSS 像素位移（已按布局缩放，canvas 后端在已缩放的上下文里同样使用这些值） */
  tx: number;
  ty: number;
  rotDeg: number;
  scaleY: number;
}

/** 把参数姿态映射为单个图层的位移/旋转/纵向缩放（围绕角色脚底锚点）。 */
export function computeLayerTransform(layer: CharacterLayer, pose: Pose, motions: MotionSpec, scale: number): LayerTransform {
  const bw = layer.motion?.breathe ?? 0;
  const sw = layer.motion?.sway ?? 0;
  return {
    tx: pose.sway * motions.sway.translateXPx * sw * scale,
    ty: -pose.breath * motions.breathing.translateYPx * bw * scale,
    rotDeg: pose.sway * motions.sway.rotateDeg * sw,
    scaleY: 1 + pose.breath * motions.breathing.scaleY * bw,
  };
}
