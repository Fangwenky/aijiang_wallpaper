import { log } from '../bridge';

export type PomodoroPhase = 'off' | 'focus' | 'break';

export interface PomodoroPresentation {
  visible: boolean;
  phase: PomodoroPhase;
  /** 专注中 / 休息中 */
  phaseText: string;
  /** mm:ss，等宽数字展示 */
  timeText: string;
  /** 第 N 轮（round < 1 时为空） */
  roundText: string;
  /** 剩余比例 0..1（进度条 scaleX） */
  progress: number;
  /** 变更去重 key */
  key: string;
  ariaText: string;
}

export function normalizePomodoroPhase(raw: unknown): PomodoroPhase {
  if (raw === 'focus' || raw === 'break') return raw;
  return 'off';
}

export function clampSeconds(raw: unknown): number {
  const n = Math.round(Number(raw));
  if (!Number.isFinite(n)) return 0;
  return Math.max(0, Math.min(99 * 60 + 59, n));
}

export function formatRemaining(sec: unknown): string {
  const s = clampSeconds(sec);
  const m = Math.floor(s / 60);
  const r = s % 60;
  return `${String(m).padStart(2, '0')}:${String(r).padStart(2, '0')}`;
}

/** 宿主 pomodoro* 字段 → HUD 展示（纯函数，单测覆盖）。 */
export function pomodoroPresentation(input: {
  pomodoroPhase?: unknown;
  pomodoroRemainingSec?: unknown;
  pomodoroTotalSec?: unknown;
  pomodoroRound?: unknown;
}): PomodoroPresentation {
  const phase = normalizePomodoroPhase(input.pomodoroPhase);
  if (phase === 'off') {
    return { visible: false, phase, phaseText: '', timeText: '', roundText: '', progress: 0, key: '', ariaText: '' };
  }
  const remaining = clampSeconds(input.pomodoroRemainingSec);
  const total = clampSeconds(input.pomodoroTotalSec);
  const round = Math.max(0, Math.min(999, Math.round(Number(input.pomodoroRound) || 0)));
  const phaseText = phase === 'focus' ? '专注中' : '休息中';
  const timeText = formatRemaining(remaining);
  const roundText = round >= 1 ? `第 ${round} 轮` : '';
  const progress = total > 0 ? Math.max(0, Math.min(1, remaining / total)) : 0;
  const ariaText = [phaseText, timeText, roundText].filter(Boolean).join('，');
  return {
    visible: true,
    phase,
    phaseText,
    timeText,
    roundText,
    progress,
    key: `${phase}|${timeText}|${total}|${round}`,
    ariaText,
  };
}

/**
 * 番茄钟 HUD：左上角 Night Glass 胶囊（在现有桌面层 WKWebView DOM 内，pointer-events:none）。
 * 只在专注/休息时显示，off 时 display:none（零常驻开销）。
 */
export class PomodoroHudView {
  private layer: HTMLDivElement;
  private el: HTMLDivElement;
  private phaseEl: HTMLSpanElement;
  private timeEl: HTMLSpanElement;
  private roundEl: HTMLSpanElement;
  private fillEl: HTMLSpanElement;
  private stowTimer = 0;
  private currentKey = '';
  private visible = false;

  constructor() {
    this.layer = document.createElement('div');
    this.layer.className = 'schedule-hud-layer';
    this.el = document.createElement('div');
    this.el.className = 'schedule-hud';
    this.el.setAttribute('role', 'status');
    this.el.setAttribute('aria-live', 'polite');
    this.el.setAttribute('aria-atomic', 'true');
    const dot = document.createElement('span');
    dot.className = 'schedule-hud-dot';
    dot.setAttribute('aria-hidden', 'true');
    this.phaseEl = document.createElement('span');
    this.phaseEl.className = 'schedule-hud-phase';
    this.timeEl = document.createElement('span');
    this.timeEl.className = 'schedule-hud-time';
    this.roundEl = document.createElement('span');
    this.roundEl.className = 'schedule-hud-round';
    const track = document.createElement('span');
    track.className = 'schedule-hud-track';
    track.setAttribute('aria-hidden', 'true');
    this.fillEl = document.createElement('span');
    this.fillEl.className = 'schedule-hud-fill';
    track.appendChild(this.fillEl);
    this.el.append(dot, this.phaseEl, this.timeEl, this.roundEl, track);
    this.layer.appendChild(this.el);
    document.body.appendChild(this.layer);
  }

  get element(): HTMLDivElement {
    return this.el;
  }

  isVisible(): boolean {
    return this.visible;
  }

  update(input: {
    pomodoroPhase?: unknown;
    pomodoroRemainingSec?: unknown;
    pomodoroTotalSec?: unknown;
    pomodoroRound?: unknown;
  }): void {
    const p = pomodoroPresentation(input);
    if (!p.visible) {
      this.hide();
      return;
    }
    if (this.visible && p.key === this.currentKey) return;
    if (this.stowTimer) {
      window.clearTimeout(this.stowTimer);
      this.stowTimer = 0;
    }
    this.el.dataset.phase = p.phase;
    this.phaseEl.textContent = p.phaseText;
    this.timeEl.textContent = p.timeText;
    this.roundEl.textContent = p.roundText;
    this.roundEl.classList.toggle('has-round', p.roundText !== '');
    this.fillEl.style.transform = `scaleX(${p.progress.toFixed(4)})`;
    this.el.setAttribute('aria-label', p.ariaText);
    this.currentKey = p.key;
    if (!this.visible) {
      this.visible = true;
      this.el.classList.add('visible');
      void this.el.offsetWidth;
      this.el.classList.add('show');
      log(`schedule-hud shown phase=${p.phase} remaining=${p.timeText} round=${p.roundText || '-'}`);
    }
  }

  hide(): void {
    if (!this.visible) return;
    this.visible = false;
    this.currentKey = '';
    const prevPhase = this.el.dataset.phase ?? '';
    this.el.classList.remove('show');
    log(`schedule-hud hidden phase=${prevPhase}`);
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    this.stowTimer = window.setTimeout(() => {
      this.stowTimer = 0;
      if (!this.visible) {
        this.el.classList.remove('visible');
        this.el.removeAttribute('aria-label');
      }
    }, 190);
  }

  destroy(): void {
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    this.layer.remove();
  }
}
