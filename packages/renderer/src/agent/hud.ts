import { log } from '../bridge';
import { normalizeAgentState, type AgentVisualState } from './status';

/** HUD 输入：宿主聚合状态 + 可选来源/工具/会话计数（与 HostState 字段一一对应）。 */
export interface HudInput {
  state: unknown;
  label?: string;
  tool?: string;
  count?: number;
  sessionCount?: number;
  source?: string;
}

export type HudTone = Exclude<AgentVisualState, 'idle'>;

export interface HudPresentation {
  visible: boolean;
  state: AgentVisualState;
  /** 非 idle 时等于状态名；idle 时为空字符串 */
  tone: HudTone | '';
  /** 主文案：在思考 / 正在执行 Bash / 等你确认 / 完成了 / 出错了 */
  text: string;
  /** 多会话计数：· 2 个任务（<2 时为空） */
  countText: string;
  /** 右侧次级来源：Claude Code / Codex …（空则不显示） */
  sourceText: string;
  /** 需要脉冲的状态：thinking 1.6s / waiting_approval 1.2s */
  pulse: 'thinking' | 'waiting_approval' | '';
  /** done=2400ms、error=5000ms 后自动收起；活跃态 0 表示持续到状态变化 */
  stayMs: number;
  /** 无障碍朗读文案 */
  ariaText: string;
}

export const HUD_STAY_MS = { done: 2400, error: 5000 } as const;

export const HUD_STATE_TEXT: Record<HudTone, string> = {
  thinking: '在思考',
  running_tool: '正在执行工具',
  waiting_approval: '等你确认',
  done: '完成了',
  error: '出错了',
};

const COUNT_LABEL_RE = /^\d+\s*个任务/;
const HOST_AGGREGATE_LABELS = new Set(['思考中', '等待确认', '任务完成', '出错了', '工具执行中', '正在思考', '执行工具中']);

function cleanText(raw: unknown, max: number): string {
  if (typeof raw !== 'string') return '';
  const t = raw.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
  return t.slice(0, max);
}

function clampCount(raw: unknown): number {
  return Math.max(0, Math.min(99, Math.round(Number(raw) || 0)));
}

/** 来源展示名：claude-code → Claude Code、codex → Codex；未知来源原样截断。 */
export function formatAgentSource(raw: unknown): string {
  const s = cleanText(raw, 32).toLowerCase();
  if (!s) return '';
  if (s.includes('claude')) return 'Claude Code';
  if (s.includes('codex')) return 'Codex';
  if (s.includes('cursor')) return 'Cursor';
  if (s.includes('gemini')) return 'Gemini CLI';
  if (s.includes('qwen')) return 'Qwen Code';
  return cleanText(raw, 20);
}

/** 工具名优先取 host 的 agentTool；退回 label 时过滤掉聚合器生成的计数/通用文案。 */
export function hudToolName(input: Pick<HudInput, 'label' | 'tool'>): string {
  const tool = cleanText(input.tool, 24);
  if (tool) return tool;
  const label = cleanText(input.label, 24);
  if (!label || COUNT_LABEL_RE.test(label) || HOST_AGGREGATE_LABELS.has(label)) return '';
  return label;
}

/** 纯函数：Agent 聚合状态 → HUD 胶囊展示（颜色类名、文案、计数、来源、停留时长）。 */
export function hudPresentation(input: HudInput): HudPresentation {
  const state = normalizeAgentState(input.state);
  if (state === 'idle') {
    return { visible: false, state, tone: '', text: '', countText: '', sourceText: '', pulse: '', stayMs: 0, ariaText: '' };
  }
  const tone: HudTone = state;
  let text: string = HUD_STATE_TEXT[tone];
  if (state === 'running_tool') {
    const tool = hudToolName(input);
    if (tool) text = `正在执行 ${tool}`;
  }
  const tasks = Math.max(clampCount(input.count), clampCount(input.sessionCount));
  const countText = tasks >= 2 ? `· ${tasks} 个任务` : '';
  const sourceText = formatAgentSource(input.source);
  const pulse: HudPresentation['pulse'] = state === 'thinking' || state === 'waiting_approval' ? state : '';
  const stayMs = state === 'done' ? HUD_STAY_MS.done : state === 'error' ? HUD_STAY_MS.error : 0;
  const ariaText = [text, countText.replace(/^·\s*/, ''), sourceText].filter(Boolean).join('，');
  return { visible: true, state, tone, text, countText, sourceText, pulse, stayMs, ariaText };
}

export function hudKey(p: HudPresentation): string {
  return `${p.state}|${p.text}|${p.countText}|${p.sourceText}`;
}

/**
 * Agent 状态 HUD DOM（桌面层 WKWebView 内的 .hud-layer，pointer-events:none，不新建窗口/不进入命中掩码）。
 * 只有存在活跃 Agent 状态时 display:flex；隐藏时 display:none（零动画/合成开销）。
 */
export class HudView {
  private layer: HTMLDivElement;
  private el: HTMLDivElement;
  private textEl: HTMLSpanElement;
  private countEl: HTMLSpanElement;
  private sourceEl: HTMLSpanElement;
  private hideTimer = 0;
  private stowTimer = 0;
  private currentKey = '';
  private visible = false;

  constructor() {
    this.layer = document.createElement('div');
    this.layer.className = 'hud-layer';
    this.el = document.createElement('div');
    this.el.className = 'agent-hud';
    this.el.setAttribute('role', 'status');
    this.el.setAttribute('aria-live', 'polite');
    this.el.setAttribute('aria-atomic', 'true');
    const dot = document.createElement('span');
    dot.className = 'hud-dot';
    dot.setAttribute('aria-hidden', 'true');
    this.textEl = document.createElement('span');
    this.textEl.className = 'hud-text';
    this.countEl = document.createElement('span');
    this.countEl.className = 'hud-count';
    this.sourceEl = document.createElement('span');
    this.sourceEl.className = 'hud-source';
    this.el.append(dot, this.textEl, this.countEl, this.sourceEl);
    this.layer.appendChild(this.el);
    document.body.appendChild(this.layer);
  }

  get element(): HTMLDivElement {
    return this.el;
  }

  /** 当前是否可见（单测/DOM 调试用）。 */
  isVisible(): boolean {
    return this.visible;
  }

  update(input: HudInput): void {
    const p = hudPresentation(input);
    if (!p.visible) {
      this.hide('idle');
      return;
    }
    const key = hudKey(p);
    if (this.visible && key === this.currentKey) return;

    if (this.stowTimer) {
      window.clearTimeout(this.stowTimer);
      this.stowTimer = 0;
    }
    this.el.dataset.state = p.state;
    this.textEl.textContent = p.text;
    this.countEl.textContent = p.countText;
    this.sourceEl.textContent = p.sourceText;
    this.el.classList.toggle('has-count', p.countText !== '');
    this.el.classList.toggle('has-source', p.sourceText !== '');
    this.el.setAttribute('aria-label', p.ariaText);
    this.currentKey = key;

    if (this.hideTimer) {
      window.clearTimeout(this.hideTimer);
      this.hideTimer = 0;
    }
    const wasVisible = this.visible;
    if (!wasVisible) {
      this.visible = true;
      this.el.classList.add('visible');
      // 先让 display:flex 生效并完成起始样式计算，再加 .show 触发出场过渡（200ms）
      void this.el.offsetWidth;
      this.el.classList.add('show');
      log(`hud shown state=${p.state} stay=${p.stayMs} text=${p.text}`);
    } else {
      this.el.classList.add('show');
      log(`hud updated state=${p.state} stay=${p.stayMs} text=${p.text}`);
    }
    if (p.stayMs > 0) {
      const state = p.state;
      this.hideTimer = window.setTimeout(() => {
        this.hideTimer = 0;
        this.hide(`${state}-timeout`);
      }, p.stayMs);
    }
  }

  hide(reason: string): void {
    if (this.hideTimer) {
      window.clearTimeout(this.hideTimer);
      this.hideTimer = 0;
    }
    if (!this.visible) return;
    const prevState = this.el.dataset.state ?? '';
    this.visible = false;
    this.currentKey = '';
    this.el.classList.remove('show');
    log(`hud hidden state=${prevState} reason=${reason}`);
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
    if (this.hideTimer) window.clearTimeout(this.hideTimer);
    if (this.stowTimer) window.clearTimeout(this.stowTimer);
    this.layer.remove();
  }
}
