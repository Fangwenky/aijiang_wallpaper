import type { BubbleOptions, LayoutInfo } from '../types';

/** 气泡文本清理：保留换行（CSS 负责 3 行截断），去掉首尾空白与过长内容。 */
export function cleanBubbleText(raw: unknown, maxLen = 400): string {
  if (typeof raw !== 'string') return '';
  const t = raw.replace(/\r\n?/g, '\n').trim();
  return t.length > maxLen ? t.slice(0, maxLen) : t;
}

export type BubbleVariant = 'agent' | 'activity' | 'pomodoro' | 'reminder' | 'llm';

export interface BubbleShowOptions {
  variant?: BubbleVariant;
  durationMs?: number;
  /** Agent 状态名：用于状态色点缀（data-state） */
  state?: string;
  /** 延迟显示（HUD 先更新，Agent 小额气泡延迟 120ms；升级台词延迟 1.2s） */
  delayMs?: number;
}

/** 角色头顶气泡 DOM：深色玻璃质感，pointer-events:none，不参与命中掩码，不拦截桌面鼠标事件。 */
export class BubbleView {
  private layer: HTMLDivElement;
  private el: HTMLDivElement;
  private textEl: HTMLSpanElement;
  private hideTimer = 0;
  private showTimer = 0;
  private stowTimer = 0;
  private layout: LayoutInfo | null = null;
  private visible = false;

  constructor(private readonly levelUpOffset: () => number = () => 0) {
    this.layer = document.createElement('div');
    this.layer.className = 'bubble-layer';
    this.el = document.createElement('div');
    this.el.className = 'speech-bubble stowed';
    this.el.setAttribute('role', 'status');
    this.el.setAttribute('aria-live', 'polite');
    const dot = document.createElement('span');
    dot.className = 'bubble-dot';
    dot.setAttribute('aria-hidden', 'true');
    this.textEl = document.createElement('span');
    this.textEl.className = 'bubble-text';
    this.el.append(dot, this.textEl);
    this.layer.appendChild(this.el);
    document.body.appendChild(this.layer);
  }

  /** .bubble-layer 容器（升级卡复用同一层，保证定位与层级一致）。 */
  get layerEl(): HTMLDivElement {
    return this.layer;
  }

  get element(): HTMLDivElement {
    return this.el;
  }

  isVisible(): boolean {
    return this.visible;
  }

  setLayout(layout: LayoutInfo): void {
    this.layout = layout;
    if (this.visible) this.position();
  }

  /** 升级卡显隐导致锚点上移/回落时重新定位（避免与升级卡重叠）。 */
  refreshPosition(): void {
    if (this.visible) this.position();
  }

  private position(): void {
    const layout = this.layout;
    if (!layout) return;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const anchorX = layout.left + layout.width * 0.5;
    const lift = 12 + Math.max(0, this.levelUpOffset());
    this.el.style.setProperty('--bubble-lift', `${lift.toFixed(1)}px`);
    // 角色包围盒顶部上方 12px（升级卡可见时再抬高避让），气泡向上生长，不遮挡角色主体
    let top = Math.max(12, layout.top);
    this.el.style.left = `${anchorX.toFixed(1)}px`;
    this.el.style.top = `${top.toFixed(1)}px`;
    const w = this.el.offsetWidth;
    const h = this.el.offsetHeight;
    if (w > 0) {
      const margin = 16;
      const minCx = Math.min(w / 2 + margin, vw / 2);
      const maxCx = Math.max(vw - w / 2 - margin, vw / 2);
      const cx = Math.max(minCx, Math.min(maxCx, anchorX));
      this.el.style.left = `${cx.toFixed(1)}px`;
    }
    if (h > 0 && top - lift - h < 8) {
      top = Math.min(vh - 8, 8 + lift + h);
      this.el.style.top = `${top.toFixed(1)}px`;
    }
  }

  show(text: string, options: BubbleOptions, opts?: BubbleShowOptions): void {
    if (this.hideTimer) {
      window.clearTimeout(this.hideTimer);
      this.hideTimer = 0;
    }
    if (this.showTimer) {
      window.clearTimeout(this.showTimer);
      this.showTimer = 0;
    }
    const duration = Math.max(600, Math.round(opts?.durationMs ?? options.durationMs));
    const delay = Math.max(0, Math.round(opts?.delayMs ?? 0));
    const display = () => {
      this.showTimer = 0;
      if (this.stowTimer) {
        window.clearTimeout(this.stowTimer);
        this.stowTimer = 0;
      }
      const cleaned = cleanBubbleText(text);
      this.textEl.textContent = cleaned;
      const variant = opts?.variant ?? '';
      const scheduleVariant = variant === 'activity' || variant === 'pomodoro' || variant === 'reminder';
      this.el.classList.toggle('agent', variant === 'agent');
      this.el.classList.toggle('schedule', scheduleVariant);
      this.el.classList.toggle('llm', variant === 'llm');
      if (scheduleVariant) this.el.dataset.variant = variant;
      else delete this.el.dataset.variant;
      if (variant === 'agent' && opts?.state) this.el.dataset.state = opts.state;
      else delete this.el.dataset.state;
      this.el.setAttribute('aria-label', cleaned);
      const wasVisible = this.visible;
      this.visible = true;
      this.el.classList.remove('stowed');
      this.position();
      // 文本变化会改变宽高，再定位一次
      this.position();
      if (!wasVisible) void this.el.offsetWidth;
      this.el.classList.add('show');
      this.hideTimer = window.setTimeout(() => {
        this.hideTimer = 0;
        this.hide();
      }, duration);
    };
    if (delay > 0) this.showTimer = window.setTimeout(display, delay);
    else display();
  }

  hide(): void {
    if (this.showTimer) {
      window.clearTimeout(this.showTimer);
      this.showTimer = 0;
    }
    if (!this.visible) return;
    this.visible = false;
    this.el.classList.remove('show');
    this.el.removeAttribute('aria-label');
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    // 出场 140ms 结束后再 display:none，避免隐藏元素持续占用滤镜/合成层
    this.stowTimer = window.setTimeout(() => {
      this.stowTimer = 0;
      if (!this.visible) this.el.classList.add('stowed');
    }, 160);
  }

  destroy(): void {
    if (this.hideTimer) window.clearTimeout(this.hideTimer);
    if (this.showTimer) window.clearTimeout(this.showTimer);
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    this.layer.remove();
  }
}
