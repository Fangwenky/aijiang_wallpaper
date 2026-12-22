import type { HostState } from '../types';

export type AgentVisualState = 'idle' | 'thinking' | 'running_tool' | 'waiting_approval' | 'done' | 'error';

export const AGENT_STATES: AgentVisualState[] = ['idle', 'thinking', 'running_tool', 'waiting_approval', 'done', 'error'];

export interface AgentVisualInput {
  state: unknown;
  label?: string;
  count?: number;
  summary?: string;
}

export function normalizeAgentState(raw: unknown): AgentVisualState {
  if (typeof raw === 'string' && (AGENT_STATES as string[]).includes(raw)) return raw as AgentVisualState;
  return 'idle';
}

/** 应用到 #stage-root 的 CSS 类名；idle 返回空字符串。 */
export function agentVisualClass(state: AgentVisualState): string {
  return state === 'idle' ? '' : `agent-${state}`;
}

/** thinking 时闭眼表现思考；其余状态沿用眨眼动画。 */
export function agentEyeClosed(state: AgentVisualState): boolean {
  return state === 'thinking';
}

function cleanText(raw: unknown, max: number): string {
  if (typeof raw !== 'string') return '';
  const t = raw.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
  return t.slice(0, max);
}

/** Agent 状态 → 小额气泡文本（不抢焦点，不创建任何窗口）。 */
export function agentBubbleText(input: AgentVisualInput): string | null {
  const state = normalizeAgentState(input.state);
  if (state === 'idle') return null;
  const label = cleanText(input.label, 32);
  const count = Math.max(0, Math.min(99, Math.round(Number(input.count) || 0)));
  let base: string;
  switch (state) {
    case 'thinking':
      base = count >= 2 ? `${count} 个任务进行中` : '思考中…';
      break;
    case 'running_tool':
      if (count >= 2) base = label && /任务/.test(label) ? label : `${count} 个任务进行中`;
      else base = label ? `正在用 ${label}` : '执行工具中…';
      break;
    case 'waiting_approval':
      base = count >= 2 ? `等你确认（${count} 个任务）` : '等你确认一下～';
      break;
    case 'done':
      base = '任务完成啦！';
      break;
    case 'error':
      base = '出错了，看看日志吧…';
      break;
    default:
      return null;
  }
  const summary = cleanText(input.summary, 48);
  return summary ? `${base} · ${summary}` : base;
}

export function agentBubbleKey(input: AgentVisualInput): string {
  return `${normalizeAgentState(input.state)}|${cleanText(input.label, 32)}|${Math.max(0, Math.round(Number(input.count) || 0))}|${cleanText(input.summary, 48)}`;
}

/** 小额气泡显示时长：默认台词时长的 65%，夹在 1.6–3.2 s。 */
export function agentBubbleDurationMs(baseDurationMs: number): number {
  return Math.max(1600, Math.min(3200, Math.round(baseDurationMs * 0.65)));
}

export function agentStateFromHost(partial: Partial<HostState>, previous: AgentVisualState): AgentVisualState {
  if (partial.agentState === undefined) return previous;
  return normalizeAgentState(partial.agentState);
}
