import type { HostState, ReadyInfo, RendererConfig } from './types';

export interface FpsReport {
  fps: number;
  frames: number;
  targetFps: number;
  reason: string;
  hidden: boolean;
  /** 自适应帧率实际生效上限（v0.3 迭代 4 / ADR-0016） */
  effectiveFps?: number;
  /** 自适应预算级别 L0–L4 */
  level?: number;
  /** 最近一帧渲染层 JS 工作耗时（ms） */
  workMs?: number;
  /** 动态片段解码是否启用（L4 关闭） */
  clipDecode?: boolean;
  /** 帧驱动方式：raf=逐帧循环；clip-self=动态片段自播放、无 rAF；suspended=挂起 0fps */
  driver?: 'raf' | 'clip-self' | 'suspended';
}

export interface ClickReport {
  x: number;
  y: number;
}

// 宿主通过 WKUserScript 注入的 window.m0 只有三个入口：post（白名单消息上报）、
// getConfig（只读配置）、onState（订阅宿主状态）。渲染层不接触任何原生能力。
interface NativeBridge {
  post(body: Record<string, unknown>): void;
  getConfig(): Promise<RendererConfig>;
  onState(cb: (state: Partial<HostState>) => void): void;
}

interface HostSideBridge {
  setState(json: string): void;
  event(json: string): void;
}

declare global {
  interface Window {
    m0?: NativeBridge;
    m0Host?: HostSideBridge;
    __AIJIANG_BOOTSTRAP__?: RendererConfig;
  }
}

const stateListeners: Array<(state: Partial<HostState>) => void> = [];
const eventListeners: Array<(evt: Record<string, unknown>) => void> = [];

if (typeof window !== 'undefined' && !window.m0Host) {
  window.m0Host = {
    setState(json: string) {
      try {
        const parsed = JSON.parse(json) as Partial<HostState>;
        for (const cb of stateListeners) cb(parsed);
      } catch (e) {
        console.error('m0Host.setState parse error', e);
      }
    },
    event(json: string) {
      dispatchHostEvent(json);
    },
  };
}

export function onHostEvent(cb: (evt: Record<string, unknown>) => void): void {
  eventListeners.push(cb);
}

function dispatchHostEvent(json: string): void {
  try {
    const parsed = JSON.parse(json) as Record<string, unknown>;
    for (const cb of eventListeners) cb(parsed);
  } catch {
    /* ignore */
  }
}

if (typeof window !== 'undefined') {
  // 宿主 shim 的 m0Host.event 通过 CustomEvent 投递（渲染层不接触任何原生对象）
  window.addEventListener('aijiang-host-event', (e) => {
    const detail = (e as CustomEvent).detail;
    if (typeof detail === 'string') dispatchHostEvent(detail);
  });
}

function post(type: string, payload: Record<string, unknown>): void {
  const native = window.m0;
  if (native && typeof native.post === 'function') {
    try {
      native.post({ type, ...payload });
    } catch {
      /* 宿主退出后忽略 */
    }
    return;
  }
  if (type === 'error' || type === 'log') console.debug('[m0-mock]', type, payload);
}

export function bridgePresent(): boolean {
  return typeof window.m0 !== 'undefined';
}

export async function getConfig(): Promise<RendererConfig> {
  if (window.__AIJIANG_BOOTSTRAP__) return window.__AIJIANG_BOOTSTRAP__;
  if (window.m0?.getConfig) return window.m0.getConfig();
  const q = new URLSearchParams(location.search);
  return {
    version: 'dev',
    renderer: (q.get('renderer') as RendererConfig['renderer']) || 'auto',
    fps: Number(q.get('fps') || '30'),
    idleSec: 60,
    layout: q.get('layout') || 'default',
    packId: 'aijiang-original-default',
    packBase: q.get('packBase') || '../characters/aijiang-original-default/',
  };
}

export function reportReady(info: ReadyInfo): void {
  post('ready', { ...info });
}

export function reportFps(info: FpsReport): void {
  post('fps', { ...info });
}

export function reportClick(info: ClickReport): void {
  post('click', { ...info });
}

export interface BubbleReport {
  category: string;
  trigger: string;
  lineIndex: number;
}

export function reportBubble(info: BubbleReport): void {
  post('bubble', { category: String(info.category).slice(0, 24), trigger: String(info.trigger).slice(0, 24), lineIndex: info.lineIndex });
}

/** 迭代 10：请求宿主用用户配置的 OpenAI 兼容端点生成一句台词；只上报触发类型与分类（不含台词/上下文）。 */
export function requestLLM(info: { requestId: string; trigger: string; category: string }): void {
  post('llm-request', {
    requestId: String(info.requestId).slice(0, 40),
    trigger: String(info.trigger).slice(0, 24),
    category: String(info.category).slice(0, 24),
  });
}

export function reportError(message: string): void {
  post('error', { message: String(message).slice(0, 400) });
}

export function log(message: string): void {
  post('log', { message: String(message).slice(0, 400) });
}

export function onState(cb: (state: Partial<HostState>) => void): void {
  stateListeners.push(cb);
  if (window.m0?.onState) window.m0.onState(cb);
}
