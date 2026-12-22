import type { BubbleOptions, LayoutInfo } from '../types';

/** 角色头顶气泡 DOM：pointer-events:none，不参与命中掩码，不拦截桌面鼠标事件。 */
export class BubbleView {
  private layer: HTMLDivElement;
  private el: HTMLDivElement;
  private hideTimer = 0;
  private layout: LayoutInfo | null = null;
  private visible = false;

  constructor() {
    this.layer = document.createElement('div');
    this.layer.className = 'bubble-layer';
    this.layer.setAttribute('aria-hidden', 'true');
    this.el = document.createElement('div');
    this.el.className = 'speech-bubble';
    this.el.setAttribute('role', 'status');
    this.el.setAttribute('aria-live', 'polite');
    this.layer.appendChild(this.el);
    document.body.appendChild(this.layer);
  }

  setLayout(layout: LayoutInfo): void {
    this.layout = layout;
    if (this.visible) this.position();
  }

  private position(): void {
    const layout = this.layout;
    if (!layout) return;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    let cx = layout.left + layout.width * 0.5;
    // 气泡在角色头顶上方：以包围盒顶部往上留一点间距
    let top = Math.max(12, layout.top + layout.height * 0.02 - 4);
    cx = Math.max(24, Math.min(vw - 24, cx));
    this.el.style.left = `${cx.toFixed(1)}px`;
    this.el.style.top = `${top.toFixed(1)}px`;
    // 显示后测量，避免贴边/贴顶溢出（只在气泡显示时做一次）
    const w = this.el.offsetWidth;
    const h = this.el.offsetHeight;
    if (w > 0) {
      const minCx = Math.min(w / 2 + 8, vw / 2);
      const maxCx = Math.max(vw - w / 2 - 8, vw / 2);
      cx = Math.max(minCx, Math.min(maxCx, cx));
      this.el.style.left = `${cx.toFixed(1)}px`;
    }
    if (h > 0 && top - h < 8) {
      const adjusted = Math.min(vh - 8, h + 8);
      this.el.style.top = `${adjusted.toFixed(1)}px`;
    }
  }

  show(text: string, options: BubbleOptions, opts?: { variant?: 'agent'; durationMs?: number }): void {
    if (this.hideTimer) {
      window.clearTimeout(this.hideTimer);
      this.hideTimer = 0;
    }
    this.el.textContent = text;
    this.el.classList.toggle('agent', opts?.variant === 'agent');
    this.el.classList.add('show');
    this.visible = true;
    this.position();
    // 强制一次布局后再定位（文本变化会改变宽高）
    this.position();
    const duration = Math.max(600, Math.round(opts?.durationMs ?? options.durationMs));
    this.hideTimer = window.setTimeout(() => {
      this.hideTimer = 0;
      this.hide();
    }, duration);
  }

  hide(): void {
    this.el.classList.remove('show');
    this.visible = false;
  }

  destroy(): void {
    if (this.hideTimer) window.clearTimeout(this.hideTimer);
    this.layer.remove();
  }
}
