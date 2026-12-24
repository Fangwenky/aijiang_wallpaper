/**
 * 绝对 CPU 时间预算的自适应帧率策略（v0.3 迭代 4 / ADR-0016）。
 *
 * 不按百分比考核（不同设备 CPU 能力不同），而是限制渲染层每秒实际花掉的 JS CPU 时间：
 *  - 每次 render() 用 performance.now() 实测工作耗时 workMs；
 *  - 以 2s 窗口累计 workMs/s（预算默认 10 ms/s），超过预算 ×1.15 连续一窗口就降一级；
 *  - 低于预算 ×0.5 且已稳定 12s 才尝试升一级（迟滞避免来回抖动）；
 *  - 最低两级改用静态 poster（clipDecode=false）：停止动画 WebP 解码，只保留 CSS 呼吸/摆动变换。
 *
 * 级别（fps 为显示刷新上限，实际取 min(hostTargetFps, level.fps)）：
 *   L0 30fps + 动态片段；L1 24fps + 片段；L2 20fps + 片段；L3 15fps + 片段；L4 15fps 静态 poster。
 */
export interface FrameLevel {
  fps: number;
  clipDecode: boolean;
}

export const FRAME_LEVELS: FrameLevel[] = [
  { fps: 30, clipDecode: true },
  { fps: 24, clipDecode: true },
  { fps: 20, clipDecode: true },
  { fps: 15, clipDecode: true },
  { fps: 15, clipDecode: false },
];

export const MAX_FRAME_LEVEL = FRAME_LEVELS.length - 1;

export interface BudgetOptions {
  /** 每秒允许的渲染层 JS 工作毫秒数预算（ms/s，绝对口径） */
  budgetMsPerSec?: number;
  /** 统计窗口（ms） */
  windowMs?: number;
  /** 两次降级之间的最短间隔（ms） */
  minDowngradeDwellMs?: number;
  /** 两次升级之间的最短间隔（ms） */
  minUpgradeDwellMs?: number;
  /** 允许动态片段解码（false 时所有级别都只显示静态 poster） */
  allowClipDecode?: boolean;
}

export function effectiveFpsFor(level: FrameLevel, hostTargetFps: number): number {
  const host = Math.max(0, Math.min(60, Math.round(hostTargetFps)));
  if (host <= 0) return 0;
  return Math.max(1, Math.min(host, level.fps));
}

/** 是否进入挂起态：宿主目标 0fps（锁屏/遮挡/空闲/暂停/停用/电池）或页面不可见。 */
export function isSuspendedState(hostTargetFps: number, hidden: boolean): boolean {
  return hidden || !(hostTargetFps > 0);
}

export class AdaptiveFrameBudget {
  readonly budgetMsPerSec: number;
  private readonly windowMs: number;
  private readonly minDowngradeDwellMs: number;
  private readonly minUpgradeDwellMs: number;
  private readonly allowClipDecode: boolean;
  private levelIndex = 0;
  private windowStart = 0;
  private workSumMs = 0;
  private windowSamples = 0;
  private cadenceSamples = 0;
  private slowFrames = 0;
  private lastLevelChange = -1e12;
  private lastCost = 0;
  private lastSlowRatioValue = 0;

  constructor(opts: BudgetOptions = {}) {
    this.budgetMsPerSec = opts.budgetMsPerSec ?? 10;
    this.windowMs = opts.windowMs ?? 2000;
    this.minDowngradeDwellMs = opts.minDowngradeDwellMs ?? 3000;
    this.minUpgradeDwellMs = opts.minUpgradeDwellMs ?? 12000;
    this.allowClipDecode = opts.allowClipDecode ?? true;
  }

  get level(): number {
    return this.levelIndex;
  }

  get lastCostMsPerSec(): number {
    return this.lastCost;
  }

  /** 最近窗口内慢帧比例（帧间隔 > 期望 ×1.5，反映慢设备上合成/解码跟不上） */
  get lastSlowRatio(): number {
    return this.lastSlowRatioValue;
  }

  current(hostTargetFps: number): FrameLevel {
    const base = FRAME_LEVELS[this.levelIndex]!;
    return { fps: effectiveFpsFor(base, hostTargetFps), clipDecode: base.clipDecode && this.allowClipDecode };
  }

  reset(nowMs: number): void {
    this.levelIndex = 0;
    this.windowStart = nowMs;
    this.workSumMs = 0;
    this.windowSamples = 0;
    this.cadenceSamples = 0;
    this.slowFrames = 0;
    this.lastLevelChange = -1e12;
    this.lastCost = 0;
    this.lastSlowRatioValue = 0;
  }

  /**
   * 记录一次渲染耗时（ms）并返回新的自适应级别；纯逻辑便于单测。
   * frameGapMs 为本次与上次实际渲染间隔（可省略）；若显著超过目标帧间隔（>1.5×），
   * 记为慢帧——慢设备上即使 JS 自身很省，合成/解码跟不上也会触发降级，保证绝对预算。
   */
  record(nowMs: number, workMs: number, hostTargetFps: number, frameGapMs?: number): FrameLevel {
    if (this.windowStart <= 0) {
      this.windowStart = nowMs;
    }
    const w = Number.isFinite(workMs) ? Math.max(0, workMs) : 0;
    this.workSumMs += w;
    this.windowSamples += 1;
    const hostFps = Math.max(0, hostTargetFps);
    const eff = effectiveFpsFor(this.current(hostFps), hostFps);
    if (typeof frameGapMs === 'number' && frameGapMs > 0 && eff > 0) {
      this.cadenceSamples += 1;
      const expectedGap = 1000 / eff;
      if (frameGapMs > expectedGap * 1.5 + 6) this.slowFrames += 1;
    }
    const elapsed = nowMs - this.windowStart;
    if (elapsed >= this.windowMs && this.windowSamples >= 4) {
      const costMsPerSec = this.workSumMs / (elapsed / 1000);
      this.lastCost = costMsPerSec;
      const slowRatio = this.cadenceSamples >= 4 ? this.slowFrames / this.cadenceSamples : 0;
      this.lastSlowRatioValue = slowRatio;
      this.windowStart = nowMs;
      this.workSumMs = 0;
      this.windowSamples = 0;
      this.cadenceSamples = 0;
      this.slowFrames = 0;
      const overBudget = costMsPerSec > this.budgetMsPerSec * 1.15;
      const janky = slowRatio > 0.3;
      if ((overBudget || janky) && this.levelIndex < MAX_FRAME_LEVEL
          && nowMs - this.lastLevelChange >= this.minDowngradeDwellMs) {
        this.levelIndex += 1;
        this.lastLevelChange = nowMs;
      } else if (!overBudget && !janky && costMsPerSec < this.budgetMsPerSec * 0.5 && this.levelIndex > 0
          && nowMs - this.lastLevelChange >= this.minUpgradeDwellMs) {
        this.levelIndex -= 1;
        this.lastLevelChange = nowMs;
      }
    }
    return this.current(hostTargetFps);
  }
}
