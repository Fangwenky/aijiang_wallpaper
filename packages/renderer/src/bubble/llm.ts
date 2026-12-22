import type { SpeechDecision } from './scheduler';

/** 迭代 10：LLM 对话增强（渲染层侧）。渲染层 CSP connect-src 'none' 不联网：
 *  这里只在触发「偶尔说话 / 点击」时向宿主发一个白名单 llm-request（只含 requestId/trigger/category），
 *  由宿主 URLSession 请求用户配置的端点；成功回 llm-reply 显示气泡，失败回 llm-fallback 回退本地台词。 */

export type LLMTrigger = 'occasional' | 'click';

export interface LLMRequestPayload {
  type: 'llm-request';
  requestId: string;
  trigger: LLMTrigger;
  category: string;
}

export interface LLMPendingInfo {
  requestId: string;
  decision: SpeechDecision;
  createdAt: number;
}

export type LLMOutcome =
  | { kind: 'reply'; requestId: string; text: string; decision: SpeechDecision }
  | { kind: 'fallback'; requestId: string; reason: string; decision: SpeechDecision };

export const LLM_RENDERER_TIMEOUT_MS = 7000;
export const LLM_MAX_REPLY_LEN = 160;

export function isLLMTrigger(trigger: string): trigger is LLMTrigger {
  return trigger === 'occasional' || trigger === 'click';
}

/** 与宿主 LLMResponseParser.sanitize 一致：控制字符转空格、折叠空白、去首尾、限制长度。 */
export function sanitizeLLMReply(raw: unknown, maxLen = LLM_MAX_REPLY_LEN): string {
  if (typeof raw !== 'string') return '';
  const cleaned = raw
    .replace(/[\u0000-\u001f\u007f]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  if (cleaned.length > maxLen) return cleaned.slice(0, maxLen).trim();
  return cleaned;
}

/** AI 台词气泡停留时间：比本地短句略长，让用户读完；仍在 1.8–9s 内（不改变本地台词时长）。 */
export function llmBubbleDurationMs(baseMs: number, text: string): number {
  const extra = Math.max(0, text.length - 16) * 60;
  return Math.max(1800, Math.min(9000, baseMs + Math.min(2000, extra)));
}

let sessionSeq = 0;
function makeSessionPrefix(): string {
  sessionSeq += 1;
  return 's' + Math.floor(Math.random() * 1e6).toString(36) + sessionSeq;
}

/** 管理在途 LLM 请求：保存本次预测的本地 fallback 台词，等待宿主 llm-reply / llm-fallback，超时本地回退。 */
export class LLMRouter {
  private counter = 0;
  private readonly pending = new Map<string, LLMPendingInfo>();
  private readonly prefix = makeSessionPrefix();

  constructor(private readonly timeoutMs: number = LLM_RENDERER_TIMEOUT_MS) {}

  pendingCount(): number {
    return this.pending.size;
  }

  /** 仅接受 occasional / click；其它触发（升级/Agent/日程/模拟）永远走本地台词。 */
  request(decision: SpeechDecision, nowMs: number): { requestId: string; payload: LLMRequestPayload } | null {
    if (!isLLMTrigger(decision.trigger) || !decision.text) return null;
    this.counter += 1;
    const requestId = this.prefix + '-' + this.counter;
    this.pending.set(requestId, { requestId, decision, createdAt: nowMs });
    return {
      requestId,
      payload: {
        type: 'llm-request',
        requestId,
        trigger: decision.trigger,
        category: String(decision.category).slice(0, 24),
      },
    };
  }

  handleReply(requestId: string, rawText: unknown): LLMOutcome | null {
    const info = this.pending.get(requestId);
    if (!info) return null;
    this.pending.delete(requestId);
    const text = sanitizeLLMReply(rawText);
    if (!text) return { kind: 'fallback', requestId, reason: 'empty-reply', decision: info.decision };
    return { kind: 'reply', requestId, text, decision: info.decision };
  }

  handleFallback(requestId: string, reason: unknown): LLMOutcome | null {
    const info = this.pending.get(requestId);
    if (!info) return null;
    this.pending.delete(requestId);
    const r = typeof reason === 'string' && reason.length > 0 ? reason.slice(0, 32) : 'error';
    return { kind: 'fallback', requestId, reason: r, decision: info.decision };
  }

  /** 超时未收到宿主回包：回退到预选的本地台词（宿主自身也有 5s 超时，这里是第二道保险）。 */
  expire(nowMs: number): LLMOutcome[] {
    const out: LLMOutcome[] = [];
    for (const [id, info] of this.pending) {
      if (nowMs - info.createdAt >= this.timeoutMs) {
        this.pending.delete(id);
        out.push({ kind: 'fallback', requestId: id, reason: 'renderer-timeout', decision: info.decision });
      }
    }
    return out;
  }

  /** 关闭 LLM / 重建时立即把在途请求回退为本地台词，避免气泡一直等待。 */
  flush(reason = 'disabled'): LLMOutcome[] {
    const out: LLMOutcome[] = [];
    for (const [id, info] of this.pending) {
      this.pending.delete(id);
      out.push({ kind: 'fallback', requestId: id, reason, decision: info.decision });
    }
    return out;
  }
}
