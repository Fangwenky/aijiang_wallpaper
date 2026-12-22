import { log } from '../bridge';
import type { LayoutInfo } from '../types';

/** 待机活动 / 番茄钟 / 休息（与宿主 Schedule.swift 的 ActivityID 对齐）。 */
export type ActivityId = 'idle' | 'daze' | 'reading' | 'tea' | 'nap' | 'sleep' | 'focus' | 'break';

export const ACTIVITY_IDS: ActivityId[] = ['idle', 'daze', 'reading', 'tea', 'nap', 'sleep', 'focus', 'break'];

export function normalizeActivity(raw: unknown): ActivityId {
  if (typeof raw === 'string' && (ACTIVITY_IDS as string[]).includes(raw)) return raw as ActivityId;
  return 'idle';
}

/** 打瞌睡/休息时闭眼（由主循环合并进 renderer 的 blinkClosed，不改变角色包本身）。 */
export function activityEyeClosed(id: ActivityId): boolean {
  return id === 'nap' || id === 'sleep';
}

/** 道具尺寸/内容全部由代码绘制（原创 SVG），不引入第三方素材、不发起网络请求。 */
const PROP_SVG: Record<Exclude<ActivityId, 'idle'>, string> = {
  daze: `<svg viewBox="0 0 48 48" aria-hidden="true">
  <circle class="daze-dot d1" cx="9" cy="35" r="5.5" fill="currentColor"/>
  <circle class="daze-dot d2" cx="22" cy="25" r="4.2" fill="currentColor"/>
  <circle class="daze-dot d3" cx="33" cy="16" r="3.2" fill="currentColor"/>
</svg>`,
  reading: `<svg viewBox="0 0 76 56" aria-hidden="true">
  <path d="M38 14 C31 9 19 8 9 10 V46 C19 44 31 45 38 50 Z" fill="rgba(10,15,34,.82)" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>
  <path d="M38 14 C45 9 57 8 67 10 V46 C57 44 45 45 38 50 Z" fill="rgba(10,15,34,.74)" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>
  <path d="M38 14 V50" stroke="currentColor" stroke-width="1.4" opacity=".65"/>
  <path d="M17 20 C22 19 27 20 32 22 M17 27 C22 26 27 27 32 29 M17 34 C22 33 27 34 32 36" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" opacity=".42"/>
  <path d="M44 22 C49 20 54 19 59 20 M44 29 C49 27 54 26 59 27 M44 36 C49 34 54 33 59 34" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" opacity=".42"/>
  <path d="M53 12 V27 L56.5 24.2 L60 27 V12 Z" fill="currentColor" opacity=".82"/>
</svg>`,
  tea: `<svg viewBox="0 0 64 62" aria-hidden="true">
  <g fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" opacity=".68">
    <path class="steam s1" d="M25 22 C23 18 27 15 25 10"/>
    <path class="steam s2" d="M35 20 C33 16 37 13 35 8"/>
  </g>
  <path d="M15 28 H45 V37 C45 45 38.5 51 30 51 C21.5 51 15 45 15 37 Z" fill="rgba(10,15,34,.8)" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/>
  <path d="M45 31 H49 C53 31 55.5 34 55.5 37.5 C55.5 41 52.5 43.5 48.5 43.5 H45" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>
  <ellipse cx="30" cy="55.5" rx="21" ry="3.2" fill="rgba(10,15,34,.55)" stroke="currentColor" stroke-width="1" stroke-opacity=".38"/>
  <path d="M19 32.5 H41" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" opacity=".45"/>
</svg>`,
  nap: `<svg viewBox="0 0 60 56" aria-hidden="true">
  <text class="zz z1" x="4" y="46" font-size="14" font-weight="700" fill="currentColor">z</text>
  <text class="zz z2" x="18" y="34" font-size="17" font-weight="700" fill="currentColor">z</text>
  <text class="zz z3" x="33" y="20" font-size="21" font-weight="700" fill="currentColor">Z</text>
</svg>`,
  sleep: `<svg viewBox="0 0 64 60" aria-hidden="true">
  <path class="sleep-moon" d="M46 8 A11 11 0 1 0 56 25 A8.6 8.6 0 0 1 46 8 Z" fill="currentColor" opacity=".72"/>
  <text class="zz z1" x="4" y="50" font-size="13" font-weight="700" fill="currentColor">z</text>
  <text class="zz z2" x="16" y="40" font-size="16" font-weight="700" fill="currentColor">z</text>
  <text class="zz z3" x="30" y="28" font-size="19" font-weight="700" fill="currentColor">Z</text>
</svg>`,
  focus: `<svg viewBox="0 0 200 200" preserveAspectRatio="none" aria-hidden="true">
  <ellipse cx="100" cy="100" rx="78" ry="88" fill="none" stroke="currentColor" stroke-width="2" stroke-opacity=".28" stroke-dasharray="5 9"/>
  <ellipse class="focus-arc" cx="100" cy="100" rx="78" ry="88" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-dasharray="140 380" opacity=".85"/>
</svg>`,
  break: `<svg viewBox="0 0 56 56" aria-hidden="true">
  <circle class="break-core" cx="28" cy="28" r="8.5" fill="currentColor" opacity=".28" stroke="currentColor" stroke-width="1.6"/>
  <g fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" opacity=".85">
    <path d="M28 9 V15"/><path d="M28 41 V47"/><path d="M9 28 H15"/><path d="M41 28 H47"/>
    <path d="M14.5 14.5 L18.8 18.8"/><path d="M37.2 37.2 L41.5 41.5"/><path d="M41.5 14.5 L37.2 18.8"/><path d="M18.8 37.2 L14.5 41.5"/>
  </g>
</svg>`,
};

interface Placement {
  x: number;
  y: number;
  w?: number;
  h?: number;
}

function placementFor(id: ActivityId, layout: LayoutInfo): Placement {
  const { left, top, width, height } = layout;
  switch (id) {
    case 'daze':
      return { x: left + width * 0.74, y: top + height * 0.12 };
    case 'reading':
      return { x: left + width * 0.52, y: top + height * 0.72 };
    case 'tea':
      return { x: left + width * 0.66, y: top + height * 0.66 };
    case 'nap':
    case 'sleep':
      return { x: left + width * 0.78, y: top + height * 0.08 };
    case 'break':
      return { x: left + width * 0.78, y: top + height * 0.13 };
    case 'focus':
      return {
        x: left + width * 0.5,
        y: top + height * 0.46,
        w: Math.max(160, width * 0.78),
        h: Math.max(220, height * 0.70),
      };
    default:
      return { x: left + width * 0.5, y: top + height * 0.5 };
  }
}

/**
 * 待机活动道具层：全部存在于现有桌面层 WKWebView DOM 内（pointer-events:none），
 * 不新建窗口/不进入命中掩码/不联网；idle 时整层 display:none，零常驻动画与合成开销。
 */
export class ActivityView {
  private layer: HTMLDivElement;
  private propEls = new Map<ActivityId, HTMLDivElement>();
  private current: ActivityId = 'idle';
  private layout: LayoutInfo | null = null;

  constructor() {
    this.layer = document.createElement('div');
    this.layer.className = 'activity-layer empty';
    this.layer.dataset.activity = 'idle';
    for (const id of Object.keys(PROP_SVG) as Array<Exclude<ActivityId, 'idle'>>) {
      const el = document.createElement('div');
      el.className = 'activity-prop';
      el.dataset.prop = id;
      el.setAttribute('aria-hidden', 'true');
      el.innerHTML = `<div class="activity-art">${PROP_SVG[id]}</div>`;
      this.propEls.set(id, el);
      this.layer.appendChild(el);
    }
    document.body.appendChild(this.layer);
  }

  currentId(): ActivityId {
    return this.current;
  }

  setLayout(layout: LayoutInfo): void {
    this.layout = layout;
    const el = this.propEls.get(this.current);
    if (el) this.position(el, this.current);
  }

  update(raw: unknown, layout?: LayoutInfo): void {
    if (layout) this.layout = layout;
    const id = normalizeActivity(raw);
    const prev = this.current;
    this.current = id;
    this.layer.classList.toggle('empty', id === 'idle');
    this.layer.dataset.activity = id;
    for (const [pid, el] of this.propEls) {
      const on = pid === id;
      el.classList.toggle('show', on);
      if (on && this.layout) this.position(el, pid);
    }
    if (prev !== id) log(`activity props id=${id} prev=${prev}`);
  }

  private position(el: HTMLDivElement, id: ActivityId): void {
    const layout = this.layout;
    if (!layout) return;
    const p = placementFor(id, layout);
    el.style.left = `${p.x.toFixed(1)}px`;
    el.style.top = `${p.y.toFixed(1)}px`;
    if (p.w !== undefined) el.style.width = `${p.w.toFixed(1)}px`;
    if (p.h !== undefined) el.style.height = `${p.h.toFixed(1)}px`;
  }

  destroy(): void {
    this.layer.remove();
  }
}
