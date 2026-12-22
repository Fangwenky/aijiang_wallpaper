import type { BubbleCategory, BubbleOptions, HostState } from '../types';
import type { DialoguePack } from './dialogue';

export type BubbleTrigger = 'occasional' | 'click' | 'levelup' | 'idle';

export interface SpeechDecision {
  category: BubbleCategory;
  text: string;
  trigger: BubbleTrigger;
  lineIndex: number;
}

export interface BubbleContext {
  reason: string;
  targetFps: number;
  idle: boolean;
  battery: boolean;
  hour: number;
}

export const FALLBACK_CHAINS: Record<BubbleCategory, BubbleCategory[]> = {
  standby: ['standby', 'night', 'click'],
  night: ['night', 'standby', 'click'],
  idle: ['idle', 'standby', 'click'],
  battery: ['battery', 'standby', 'click'],
  click: ['click', 'standby'],
  levelup: ['levelup', 'click', 'standby'],
};

/**
 * 气泡调度器（纯逻辑，便于单测）：
 * - 偶尔说话：按 min/max 间隔调度，受全局冷却与状态门控（仅 standby/battery 主动开口）；
 * - 点击互动：独立点击冷却，不受偶尔说话间隔限制；
 * - 按状态选词：夜间/空闲/电池/待机分类，分类缺失时回退；
 * - 升级台词：无视冷却、优先展示，支持 {level} 占位符。
 */
export class BubbleScheduler {
  private nextOccasionalAt = 0;
  private lastSpokenAt = -1e12;
  private lastClickAt = -1e12;
  private lastText: Partial<Record<BubbleCategory, string>> = {};
  private wasActive = true;
  private started = false;

  constructor(
    private readonly pack: DialoguePack,
    readonly options: BubbleOptions,
    private readonly rng: () => number = Math.random,
  ) {}

  start(nowMs: number): void {
    this.started = true;
    this.wasActive = true;
    this.nextOccasionalAt = nowMs + this.randomIntervalMs();
  }

  private randomIntervalMs(): number {
    const min = this.options.minIntervalSec * 1000;
    const max = this.options.maxIntervalSec * 1000;
    return min + this.rng() * Math.max(0, max - min);
  }

  private cooldownRemaining(nowMs: number): number {
    return this.options.cooldownSec * 1000 - (nowMs - this.lastSpokenAt);
  }

  private categoryForContext(ctx: BubbleContext): BubbleCategory {
    if (ctx.hour >= 22 || ctx.hour < 6) return 'night';
    if (ctx.idle) return 'idle';
    if (ctx.battery) return 'battery';
    return 'standby';
  }

  private chooseLine(category: BubbleCategory, nowMs: number, trigger: BubbleTrigger, level?: number): SpeechDecision | null {
    for (const cat of FALLBACK_CHAINS[category]) {
      const lines = this.pack.lines[cat];
      if (!lines || lines.length === 0) continue;
      let idx = Math.floor(this.rng() * lines.length) % lines.length;
      if (lines.length > 1 && lines[idx] === this.lastText[cat]) idx = (idx + 1) % lines.length;
      let text = lines[idx]!;
      if (trigger === 'levelup') text = text.replace(/\{level\}/g, String(level ?? 1));
      this.lastText[cat] = text;
      this.lastSpokenAt = nowMs;
      return { category: cat, text, trigger, lineIndex: idx };
    }
    return null;
  }

  /** 每帧/低频调用：判断是否该主动说话，条件满足时返回一句台词。 */
  maybeOccasional(nowMs: number, ctx: BubbleContext): SpeechDecision | null {
    if (!this.options.enabled) return null;
    if (!this.started) this.start(nowMs);
    const active = (ctx.reason === 'standby' || ctx.reason === 'battery') && ctx.targetFps > 0;
    if (!active) {
      this.wasActive = false;
      return null;
    }
    if (!this.wasActive) {
      // 从非活跃状态恢复时，重新安排下一次说话，避免解锁/唤醒瞬间立刻刷台词
      this.wasActive = true;
      this.nextOccasionalAt = nowMs + this.randomIntervalMs();
      return null;
    }
    if (nowMs < this.nextOccasionalAt) return null;
    if (this.cooldownRemaining(nowMs) > 0) {
      this.nextOccasionalAt = nowMs + this.randomIntervalMs();
      return null;
    }
    const decision = this.chooseLine(this.categoryForContext(ctx), nowMs, 'occasional');
    this.nextOccasionalAt = nowMs + this.randomIntervalMs();
    return decision;
  }

  /** 点击互动台词：受 clickCooldownSec 与全局冷却约束（升级/重置等优先事件除外）。 */
  onClick(nowMs: number, _ctx: BubbleContext): SpeechDecision | null {
    if (!this.options.enabled) return null;
    if (this.options.clickCooldownSec > 0 && nowMs - this.lastClickAt < this.options.clickCooldownSec * 1000) return null;
    if (this.cooldownRemaining(nowMs) > 0) return null;
    this.lastClickAt = nowMs;
    const decision = this.chooseLine('click', nowMs, 'click');
    if (decision) this.nextOccasionalAt = nowMs + this.randomIntervalMs();
    return decision;
  }

  /** 状态切换：进入空闲时最多说一次 idle 台词（同样受全局冷却约束）。 */
  onStateChange(nowMs: number, prev: HostState, next: HostState, ctx: BubbleContext): SpeechDecision | null {
    if (!this.options.enabled) return null;
    if (next.idle && !prev.idle && next.targetFps === 0) {
      if (this.cooldownRemaining(nowMs) > 0) return null;
      return this.chooseLine('idle', nowMs, 'idle');
    }
    return null;
  }

  /** 升级台词：最高优先级，无视冷却与时间间隔。 */
  onLevelUp(nowMs: number, level: number): SpeechDecision | null {
    if (!this.options.enabled) return null;
    const decision = this.chooseLine('levelup', nowMs, 'levelup', level);
    if (decision) {
      this.nextOccasionalAt = nowMs + this.randomIntervalMs();
      this.lastClickAt = nowMs;
    }
    return decision;
  }
}
