import { describe, expect, it } from 'vitest';
import {
  AGENT_STATES,
  agentBubbleDurationMs,
  agentBubbleKey,
  agentBubbleText,
  agentEyeClosed,
  agentStateFromHost,
  agentVisualClass,
  normalizeAgentState,
} from '../src/agent/status';

describe('agent state mapping', () => {
  it('normalizes unknown states to idle', () => {
    for (const s of AGENT_STATES) expect(normalizeAgentState(s)).toBe(s);
    expect(normalizeAgentState('bogus')).toBe('idle');
    expect(normalizeAgentState(undefined)).toBe('idle');
  });

  it('maps states to CSS classes and thinking eye state', () => {
    expect(agentVisualClass('idle')).toBe('');
    expect(agentVisualClass('thinking')).toBe('agent-thinking');
    expect(agentVisualClass('running_tool')).toBe('agent-running_tool');
    expect(agentVisualClass('waiting_approval')).toBe('agent-waiting_approval');
    expect(agentVisualClass('done')).toBe('agent-done');
    expect(agentVisualClass('error')).toBe('agent-error');
    expect(agentEyeClosed('thinking')).toBe(true);
    expect(agentEyeClosed('running_tool')).toBe(false);
  });

  it('builds short non-focus-stealing bubble lines', () => {
    expect(agentBubbleText({ state: 'idle' })).toBeNull();
    expect(agentBubbleText({ state: 'thinking' })).toBe('思考中…');
    expect(agentBubbleText({ state: 'running_tool', label: 'Bash', count: 1 })).toBe('正在用 Bash');
    expect(agentBubbleText({ state: 'running_tool', label: '2 个任务进行中', count: 2 })).toBe('2 个任务进行中');
    expect(agentBubbleText({ state: 'running_tool', count: 2 })).toBe('2 个任务进行中');
    expect(agentBubbleText({ state: 'waiting_approval', label: '等待确认', count: 2 })).toBe('等你确认（2 个任务）');
    expect(agentBubbleText({ state: 'done' })).toBe('任务完成啦！');
    expect(agentBubbleText({ state: 'error' })).toBe('出错了，看看日志吧…');
  });

  it('only appends sanitized summary when host provides it (explicit opt-in)', () => {
    expect(agentBubbleText({ state: 'done', summary: '  修好了\n测试通过  ' })).toBe('任务完成啦！ · 修好了 测试通过');
    const long = agentBubbleText({ state: 'error', summary: 'x'.repeat(200) });
    expect(long?.length).toBeLessThanOrEqual(80);
    expect(agentBubbleKey({ state: 'done', summary: 'a\nb' })).toBe('done||0|a b');
  });

  it('preserves previous state when host payload omits agent fields', () => {
    expect(agentStateFromHost({}, 'thinking')).toBe('thinking');
    expect(agentStateFromHost({ agentState: 'done' }, 'thinking')).toBe('done');
  });

  it('uses compact agent bubble duration clamped to 1.6-3.2s', () => {
    expect(agentBubbleDurationMs(4200)).toBe(2730);
    expect(agentBubbleDurationMs(1000)).toBe(1600);
    expect(agentBubbleDurationMs(10000)).toBe(3200);
  });
});
