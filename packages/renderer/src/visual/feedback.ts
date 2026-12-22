import { log } from '../bridge';
import type { LayoutInfo } from '../types';

/** 动效时长（docs/design/ui-redesign.md §2.4 / §6），单测锁定，避免实现漂移。 */
export const MOTION = {
  bubbleInMs: 180,
  bubbleOutMs: 140,
  hudInMs: 200,
  hudOutMs: 180,
  hudColorMs: 160,
  levelUpInMs: 240,
  levelUpStayMs: 2800,
  levelUpOutMs: 200,
  heartMs: 700,
  gainMs: 600,
  maxHeartsPerClick: 3,
  heartStaggerMs: 80,
  agentBubbleDelayMs: 120,
  levelUpBubbleDelayMs: 1200,
} as const;

export function prefersReducedMotion(): boolean {
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return false;
  return window.matchMedia('(prefers-reduced-motion: reduce)').matches;
}

/** 升级卡经验条填充比例（0..1，保留 3 位小数，纯函数便于单测）。 */
export function levelUpRatio(xpInLevel: unknown, xpNeeded: unknown): number {
  const xp = Math.max(0, Math.round(Number(xpInLevel) || 0));
  const need = Math.max(1, Math.round(Number(xpNeeded) || 60));
  return Math.max(0, Math.min(1, Math.round((xp / need) * 1000) / 1000));
}

export function levelUpXpText(xpInLevel: unknown, xpNeeded: unknown): string {
  const xp = Math.max(0, Math.round(Number(xpInLevel) || 0));
  const need = Math.max(1, Math.round(Number(xpNeeded) || 60));
  return `${xp} / ${need} XP`;
}

export interface LevelUpInfo {
  level: number;
  xpInLevel?: number;
  xpNeeded?: number;
}

/** 点击爱心 SVG（项目原创简单心形路径，无外部图片）。 */
export function createHeartSvg(): SVGSVGElement {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS(ns, 'path');
  path.setAttribute('d', 'M12 20.6C12 20.6 3.8 15.7 3.8 9.6C3.8 6.4 6.2 4.2 9 4.2C10.5 4.2 11.5 4.9 12 5.9C12.5 4.9 13.5 4.2 15 4.2C17.8 4.2 20.2 6.4 20.2 9.6C20.2 15.7 12 20.6 12 20.6Z');
  path.setAttribute('fill', 'currentColor');
  svg.appendChild(path);
  return svg;
}

function prefersReducedMotionOpt(over?: boolean): boolean {
  return over ?? prefersReducedMotion();
}

/** 点击爱心：主题 accent 色 20px，700ms 上浮 48px 淡出；一次点击最多 3 个（间隔 80ms）。 */
export function spawnClickHearts(x: number, y: number, opts?: { durationMs?: number; reducedMotion?: boolean }): void {
  const reduced = prefersReducedMotionOpt(opts?.reducedMotion);
  const duration = Math.min(2000, Math.max(300, Math.round(opts?.durationMs ?? MOTION.heartMs)));
  const offsets: Array<[number, number]> = [[-8, 6], [0, 0], [8, 10]];
  for (let i = 0; i < MOTION.maxHeartsPerClick; i++) {
    const ox = offsets[i]![0];
    const oy = offsets[i]![1];
    window.setTimeout(() => {
      const el = document.createElement('div');
      el.className = 'click-heart';
      el.style.left = `${(x + ox).toFixed(1)}px`;
      el.style.top = `${(y - oy).toFixed(1)}px`;
      el.appendChild(createHeartSvg());
      document.body.appendChild(el);
      // 注意：ease 曲线放在关键帧分段上（整体 linear），确保 700ms 时间轴与「400ms 后才开始淡出」一致；
      // 若把 cubic-bezier(0.2,0.7,0.3,1) 作用于整段动画，前段进度过快会让爱心几乎瞬间消失。
      const frames: Keyframe[] = reduced
        ? [
            { opacity: 0, easing: 'ease-out' },
            { opacity: 1, offset: 0.16, easing: 'linear' },
            { opacity: 1, offset: 0.58, easing: 'ease-in' },
            { opacity: 0 },
          ]
        : [
            { transform: 'translateY(0) scale(0.55)', opacity: 0, easing: 'cubic-bezier(0.2, 0.7, 0.3, 1)' },
            { transform: 'translateY(-10px) scale(1)', opacity: 1, offset: 0.16, easing: 'ease-out' },
            { transform: 'translateY(-30px) scale(1)', opacity: 1, offset: 0.58, easing: 'ease-in' },
            { transform: 'translateY(-48px) scale(0.92)', opacity: 0 },
          ];
      if (typeof el.animate === 'function') {
        const anim = el.animate(frames, { duration, easing: 'linear' });
        anim.onfinish = () => el.remove();
      } else {
        window.setTimeout(() => el.remove(), duration + 60);
      }
    }, i * MOTION.heartStaggerMs);
  }
}

/** 点击涨好感的轻量浮字「+2」：点击点右上 8px，上浮 24px / 600ms / 淡出（深色玻璃小胶囊保证浅色主题对比度）。 */
export function spawnGain(x: number, y: number, gained: unknown, opts?: { reducedMotion?: boolean }): void {
  const n = Math.round(Number(gained) || 0);
  if (!(n > 0)) return;
  const reduced = prefersReducedMotionOpt(opts?.reducedMotion);
  const el = document.createElement('div');
  el.className = 'click-gain';
  el.textContent = `+${n}`;
  el.style.left = `${(x + 8).toFixed(1)}px`;
  el.style.top = `${(y - 8).toFixed(1)}px`;
  document.body.appendChild(el);
  const frames: Keyframe[] = reduced
    ? [
        { opacity: 0, easing: 'ease-out' },
        { opacity: 1, offset: 0.2, easing: 'linear' },
        { opacity: 1, offset: 0.65, easing: 'ease-in' },
        { opacity: 0 },
      ]
    : [
        { transform: 'translateY(0)', opacity: 0, easing: 'cubic-bezier(0.2, 0.7, 0.3, 1)' },
        { transform: 'translateY(-6px)', opacity: 1, offset: 0.2, easing: 'ease-out' },
        { transform: 'translateY(-16px)', opacity: 1, offset: 0.65, easing: 'ease-in' },
        { transform: 'translateY(-24px)', opacity: 0 },
      ];
  if (typeof el.animate === 'function') {
    const anim = el.animate(frames, { duration: MOTION.gainMs, easing: 'linear' });
    anim.onfinish = () => el.remove();
  } else {
    window.setTimeout(() => el.remove(), MOTION.gainMs + 60);
  }
}

/**
 * 升级卡：复用 .bubble-layer 的轻玻璃卡片（角色头顶上方 16px）。
 * 进场 240ms / 停留 2800ms / 出场 200ms；Reduce Motion 只淡入淡出（位移由 CSS media query 去掉）。
 */
export class LevelUpView {
  private el: HTMLDivElement;
  private titleEl: HTMLSpanElement;
  private xpEl: HTMLSpanElement;
  private fillEl: HTMLSpanElement;
  private layout: LayoutInfo | null = null;
  private stayTimer = 0;
  private stowTimer = 0;
  private rafId = 0;
  private visible = false;

  constructor(
    private readonly layer: HTMLElement,
    private readonly onVisibilityChange: () => void = () => {},
  ) {
    this.el = document.createElement('div');
    this.el.className = 'levelup-card stowed';
    this.el.setAttribute('role', 'status');
    this.el.setAttribute('aria-live', 'polite');
    const head = document.createElement('div');
    head.className = 'levelup-head';
    const heart = document.createElement('span');
    heart.className = 'levelup-heart';
    heart.setAttribute('aria-hidden', 'true');
    heart.appendChild(createHeartSvg());
    this.titleEl = document.createElement('span');
    this.titleEl.className = 'levelup-title';
    head.append(heart, this.titleEl);
    const row = document.createElement('div');
    row.className = 'levelup-row';
    const track = document.createElement('span');
    track.className = 'levelup-track';
    this.fillEl = document.createElement('span');
    this.fillEl.className = 'levelup-fill';
    track.appendChild(this.fillEl);
    this.xpEl = document.createElement('span');
    this.xpEl.className = 'levelup-xp';
    row.append(track, this.xpEl);
    this.el.append(head, row);
    this.layer.appendChild(this.el);
  }

  setLayout(layout: LayoutInfo): void {
    this.layout = layout;
    if (this.visible) this.position();
  }

  isVisible(): boolean {
    return this.visible;
  }

  /** 可见时的高度（供气泡在其上方避让）。 */
  heightPx(): number {
    return this.visible ? this.el.offsetHeight : 0;
  }

  private position(): void {
    const layout = this.layout;
    if (!layout) return;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const anchorX = layout.left + layout.width * 0.5;
    let top = Math.max(12, layout.top);
    this.el.style.left = `${anchorX.toFixed(1)}px`;
    this.el.style.top = `${top.toFixed(1)}px`;
    const w = this.el.offsetWidth;
    const h = this.el.offsetHeight;
    if (w > 0) {
      const minCx = Math.min(w / 2 + 16, vw / 2);
      const maxCx = Math.max(vw - w / 2 - 16, vw / 2);
      const cx = Math.max(minCx, Math.min(maxCx, anchorX));
      this.el.style.left = `${cx.toFixed(1)}px`;
    }
    if (h > 0 && top - 16 - h < 8) {
      top = Math.min(vh - 8, 8 + 16 + h);
      this.el.style.top = `${top.toFixed(1)}px`;
    }
  }

  show(info: LevelUpInfo): void {
    if (this.stayTimer) {
      window.clearTimeout(this.stayTimer);
      this.stayTimer = 0;
    }
    if (this.stowTimer) {
      window.clearTimeout(this.stowTimer);
      this.stowTimer = 0;
    }
    if (this.rafId) cancelAnimationFrame(this.rafId);
    const level = Math.max(1, Math.min(99, Math.round(Number(info.level) || 1)));
    const xp = Math.max(0, Math.round(Number(info.xpInLevel) || 0));
    const need = Math.max(1, Math.round(Number(info.xpNeeded) || 60));
    const ratio = levelUpRatio(xp, need);
    this.titleEl.textContent = `好感度 Lv.${level}`;
    this.xpEl.textContent = levelUpXpText(xp, need);
    this.el.setAttribute('aria-label', `好感度升级到 Lv.${level}，${levelUpXpText(xp, need)}`);
    this.el.classList.remove('stowed');
    this.fillEl.style.transform = 'scaleX(0)';
    this.position();
    this.position();
    if (!this.visible) {
      this.visible = true;
      void this.el.offsetWidth;
      this.el.classList.add('show');
      log(`levelup shown level=${level} xp=${xp}/${need}`);
      this.onVisibilityChange();
    } else {
      this.el.classList.add('show');
    }
    this.rafId = requestAnimationFrame(() => {
      this.rafId = 0;
      this.fillEl.style.transform = `scaleX(${ratio})`;
    });
    this.stayTimer = window.setTimeout(() => {
      this.stayTimer = 0;
      this.hide('timeout');
    }, MOTION.levelUpStayMs);
  }

  hide(reason: string): void {
    if (this.stayTimer) {
      window.clearTimeout(this.stayTimer);
      this.stayTimer = 0;
    }
    if (this.rafId) {
      cancelAnimationFrame(this.rafId);
      this.rafId = 0;
    }
    if (!this.visible) return;
    this.visible = false;
    this.el.classList.remove('show');
    log(`levelup hidden reason=${reason}`);
    this.onVisibilityChange();
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    this.stowTimer = window.setTimeout(() => {
      this.stowTimer = 0;
      if (!this.visible) {
        this.el.classList.add('stowed');
        this.el.removeAttribute('aria-label');
      }
    }, 220);
  }

  destroy(): void {
    if (this.stayTimer) window.clearTimeout(this.stayTimer);
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    if (this.rafId) cancelAnimationFrame(this.rafId);
    this.el.remove();
  }
}
