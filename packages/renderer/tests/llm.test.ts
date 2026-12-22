import { describe, expect, it } from 'vitest';
import {
  LLM_RENDERER_TIMEOUT_MS,
  LLMRouter,
  isLLMTrigger,
  llmBubbleDurationMs,
  sanitizeLLMReply,
} from '../src/bubble/llm';
import type { SpeechDecision } from '../src/bubble/scheduler';

const decision = (over: Partial<SpeechDecision> = {}): SpeechDecision => ({
  category: 'standby',
  text: '本地台词',
  trigger: 'occasional',
  lineIndex: 0,
  ...over,
});

describe('LLM reply sanitize & duration', () => {
  it('collapses control chars and whitespace, trims and clamps length', () => {
    expect(sanitizeLLMReply('  你好\n\n世界\t呀  ')).toBe('你好 世界 呀');
    expect(sanitizeLLMReply('a'.repeat(200)).length).toBe(160);
    expect(sanitizeLLMReply('\u0000\u0007')).toBe('');
    expect(sanitizeLLMReply(undefined)).toBe('');
    expect(sanitizeLLMReply(42)).toBe('');
    expect(sanitizeLLMReply('  短句  ')).toBe('短句');
  });

  it('bubble duration extends gently for longer replies and stays bounded', () => {
    expect(llmBubbleDurationMs(4000, '你好')).toBe(4000);
    expect(llmBubbleDurationMs(4000, '这是一句稍微长一点点的回复内容呀真的挺长的')).toBeGreaterThan(4000);
    expect(llmBubbleDurationMs(4000, 'x'.repeat(120))).toBeLessThanOrEqual(9000);
    expect(llmBubbleDurationMs(1000, 'x'.repeat(120))).toBeGreaterThanOrEqual(1800);
  });

  it('only occasional and click triggers route to LLM', () => {
    expect(isLLMTrigger('occasional')).toBe(true);
    expect(isLLMTrigger('click')).toBe(true);
    expect(isLLMTrigger('levelup')).toBe(false);
    expect(isLLMTrigger('idle')).toBe(false);
    expect(isLLMTrigger('agent')).toBe(false);
    expect(isLLMTrigger('simulate')).toBe(false);
  });
});

describe('LLMRouter', () => {
  it('creates whitelisted request payload without local text and accepts reply', () => {
    const router = new LLMRouter();
    const req = router.request(decision({ trigger: 'occasional', category: 'standby', text: '秘密本地台词' }), 1000);
    expect(req).not.toBeNull();
    expect(req!.requestId).toMatch(/^[A-Za-z0-9-]{1,40}$/);
    expect(req!.payload).toEqual({ type: 'llm-request', requestId: req!.requestId, trigger: 'occasional', category: 'standby' });
    expect(JSON.stringify(req!.payload)).not.toContain('秘密本地台词');
    expect(router.pendingCount()).toBe(1);
    const out = router.handleReply(req!.requestId, '  AI 回复\n啦  ');
    expect(out).not.toBeNull();
    expect(out!.kind).toBe('reply');
    if (out!.kind === 'reply') expect(out!.text).toBe('AI 回复 啦');
    expect(router.pendingCount()).toBe(0);
    // 重复回包/未知 requestId 忽略
    expect(router.handleReply(req!.requestId, '再来一次')).toBeNull();
    expect(router.handleReply('unknown-1', 'x')).toBeNull();
    expect(router.handleFallback('unknown-1', 'x')).toBeNull();
  });

  it('click trigger works and unsupported triggers stay local', () => {
    const router = new LLMRouter();
    const click = router.request(decision({ trigger: 'click', category: 'click', text: '戳一下' }), 0);
    expect(click!.payload.trigger).toBe('click');
    expect(router.request(decision({ trigger: 'levelup' }), 0)).toBeNull();
    expect(router.request(decision({ trigger: 'idle' }), 0)).toBeNull();
    expect(router.request(decision({ trigger: 'agent' as unknown as SpeechDecision['trigger'] }), 0)).toBeNull();
    expect(router.pendingCount()).toBe(1);
  });

  it('empty or non-string reply falls back to the stored local decision', () => {
    const router = new LLMRouter();
    const local = decision({ trigger: 'click', text: '本地点击台词' });
    const req = router.request(local, 0)!;
    const out = router.handleReply(req.requestId, '   \n ');
    expect(out).not.toBeNull();
    expect(out!.kind).toBe('fallback');
    if (out!.kind === 'fallback') {
      expect(out!.reason).toBe('empty-reply');
      expect(out!.decision.text).toBe('本地点击台词');
    }
    const req2 = router.request(local, 0)!;
    const out2 = router.handleReply(req2.requestId, undefined);
    expect(out2!.kind).toBe('fallback');
  });

  it('host fallback returns local decision with clamped reason', () => {
    const router = new LLMRouter();
    const req = router.request(decision({ trigger: 'click' }), 0)!;
    const out = router.handleFallback(req.requestId, 'timeout');
    expect(out!.kind).toBe('fallback');
    if (out!.kind === 'fallback') {
      expect(out!.reason).toBe('timeout');
      expect(out!.decision.category).toBe('standby');
    }
    const req2 = router.request(decision(), 0)!;
    const out2 = router.handleFallback(req2.requestId, 'x'.repeat(100));
    if (out2!.kind === 'fallback') expect(out2!.reason.length).toBeLessThanOrEqual(32);
  });

  it('expires pending requests at timeout and flushes on disable', () => {
    const router = new LLMRouter(5000);
    const req = router.request(decision({ trigger: 'occasional' }), 1000)!;
    expect(router.expire(5999)).toHaveLength(0);
    const expired = router.expire(6000);
    expect(expired).toHaveLength(1);
    expect(expired[0]!.kind).toBe('fallback');
    if (expired[0]!.kind === 'fallback') {
      expect(expired[0]!.reason).toBe('renderer-timeout');
      expect(expired[0]!.decision.text).toBe('本地台词');
    }
    expect(router.pendingCount()).toBe(0);
    expect(router.handleReply(req.requestId, '迟到回复')).toBeNull();

    const req2 = router.request(decision({ trigger: 'click' }), 0)!;
    const req3 = router.request(decision({ trigger: 'occasional' }), 0)!;
    const flushed = router.flush('disabled');
    expect(flushed).toHaveLength(2);
    expect(flushed.every((o) => o.kind === 'fallback')).toBe(true);
    expect(router.pendingCount()).toBe(0);
    expect(router.handleReply(req2.requestId, 'x')).toBeNull();
    expect(router.handleFallback(req3.requestId, 'disabled')).toBeNull();
  });

  it('default timeout constant is strict (<= 8s)', () => {
    expect(LLM_RENDERER_TIMEOUT_MS).toBeLessThanOrEqual(8000);
    expect(LLM_RENDERER_TIMEOUT_MS).toBeGreaterThanOrEqual(3000);
  });
});
