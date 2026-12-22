import { describe, expect, it } from 'vitest';
import {
  HUD_STAY_MS,
  HUD_STATE_TEXT,
  formatAgentSource,
  hudKey,
  hudPresentation,
  hudToolName,
} from '../src/agent/hud';

describe('Agent HUD presentation', () => {
  it('hides for idle and unknown states', () => {
    for (const s of [undefined, 'idle', 'bogus', '']) {
      const p = hudPresentation({ state: s });
      expect(p.visible).toBe(false);
      expect(p.stayMs).toBe(0);
      expect(p.pulse).toBe('');
      expect(p.tone).toBe('');
    }
  });

  it('maps all five active states to Chinese copy with state tones', () => {
    expect(HUD_STATE_TEXT).toEqual({
      thinking: '在思考',
      running_tool: '正在执行工具',
      waiting_approval: '等你确认',
      done: '完成了',
      error: '出错了',
    });
    for (const state of ['thinking', 'running_tool', 'waiting_approval', 'done', 'error'] as const) {
      const p = hudPresentation({ state });
      expect(p.visible).toBe(true);
      expect(p.state).toBe(state);
      expect(p.tone).toBe(state);
      expect(p.text).toBe(HUD_STATE_TEXT[state]);
    }
  });

  it('formats running_tool with tool name and ignores aggregate count labels', () => {
    expect(hudPresentation({ state: 'running_tool', tool: 'Bash' }).text).toBe('正在执行 Bash');
    expect(hudPresentation({ state: 'running_tool', label: 'Bash' }).text).toBe('正在执行 Bash');
    expect(hudPresentation({ state: 'running_tool', label: '2 个任务进行中' }).text).toBe('正在执行工具');
    expect(hudPresentation({ state: 'running_tool', label: '工具执行中' }).text).toBe('正在执行工具');
    expect(hudToolName({ tool: 'Read', label: '2 个任务进行中' })).toBe('Read');
    expect(hudToolName({ label: '等待确认' })).toBe('');
  });

  it('appends multi-session count when 2+ tasks/sessions are active', () => {
    expect(hudPresentation({ state: 'thinking', count: 1, sessionCount: 1 }).countText).toBe('');
    expect(hudPresentation({ state: 'thinking', count: 2, sessionCount: 2 }).countText).toBe('· 2 个任务');
    expect(hudPresentation({ state: 'waiting_approval', count: 1, sessionCount: 3 }).countText).toBe('· 3 个任务');
    expect(hudPresentation({ state: 'running_tool', tool: 'Bash', count: 2, sessionCount: 2 }).text).toBe('正在执行 Bash');
  });

  it('formats source labels and only shows non-empty sources', () => {
    expect(formatAgentSource('claude-code')).toBe('Claude Code');
    expect(formatAgentSource('claude')).toBe('Claude Code');
    expect(formatAgentSource('codex')).toBe('Codex');
    expect(formatAgentSource('cursor')).toBe('Cursor');
    expect(formatAgentSource('my-agent')).toBe('my-agent');
    expect(formatAgentSource('')).toBe('');
    expect(hudPresentation({ state: 'thinking', source: '' }).sourceText).toBe('');
    expect(hudPresentation({ state: 'thinking', source: 'claude-code' }).sourceText).toBe('Claude Code');
  });

  it('sets pulse only for thinking/waiting and auto-hide stay durations per spec', () => {
    expect(hudPresentation({ state: 'thinking' }).pulse).toBe('thinking');
    expect(hudPresentation({ state: 'waiting_approval' }).pulse).toBe('waiting_approval');
    expect(hudPresentation({ state: 'running_tool' }).pulse).toBe('');
    expect(hudPresentation({ state: 'done' }).pulse).toBe('');
    expect(hudPresentation({ state: 'error' }).pulse).toBe('');
    expect(hudPresentation({ state: 'thinking' }).stayMs).toBe(0);
    expect(hudPresentation({ state: 'running_tool' }).stayMs).toBe(0);
    expect(hudPresentation({ state: 'waiting_approval' }).stayMs).toBe(0);
    expect(hudPresentation({ state: 'done' }).stayMs).toBe(2400);
    expect(hudPresentation({ state: 'error' }).stayMs).toBe(5000);
    expect(HUD_STAY_MS).toEqual({ done: 2400, error: 5000 });
  });

  it('builds aria text and stable keys for change detection', () => {
    const p = hudPresentation({ state: 'running_tool', tool: 'Bash', count: 2, sessionCount: 2, source: 'claude-code' });
    expect(p.ariaText).toBe('正在执行 Bash，2 个任务，Claude Code');
    expect(hudKey(p)).toBe('running_tool|正在执行 Bash|· 2 个任务|Claude Code');
    expect(hudKey(hudPresentation({ state: 'running_tool', tool: 'Bash' }))).not.toBe(hudKey(p));
  });
});
