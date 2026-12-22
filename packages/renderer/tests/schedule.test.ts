import { describe, expect, it } from 'vitest';
import { ACTIVITY_IDS, activityEyeClosed, normalizeActivity } from '../src/schedule/activity';
import { clampSeconds, formatRemaining, normalizePomodoroPhase, pomodoroPresentation } from '../src/schedule/pomodoro';

describe('待机活动视觉映射', () => {
  it('白名单之外的输入回退 idle', () => {
    for (const id of ACTIVITY_IDS) expect(normalizeActivity(id)).toBe(id);
    for (const bad of [undefined, null, '', 'sleeping', 'FOCUS', 42, {}]) expect(normalizeActivity(bad)).toBe('idle');
  });

  it('仅打瞌睡与空闲休息闭眼', () => {
    for (const id of ACTIVITY_IDS) {
      expect(activityEyeClosed(id)).toBe(id === 'nap' || id === 'sleep');
    }
  });

  it('活动 id 集合与宿主 ActivityID 对齐', () => {
    expect(ACTIVITY_IDS).toEqual(['idle', 'daze', 'reading', 'tea', 'nap', 'sleep', 'focus', 'break']);
  });
});

describe('番茄钟 HUD 展示', () => {
  it('阶段归一化只接受 focus / break', () => {
    expect(normalizePomodoroPhase('focus')).toBe('focus');
    expect(normalizePomodoroPhase('break')).toBe('break');
    for (const bad of ['off', 'rest', '', undefined, null, 'FOCUS']) expect(normalizePomodoroPhase(bad)).toBe('off');
  });

  it('剩余时间格式化为 mm:ss 并夹紧边界', () => {
    expect(formatRemaining(1500)).toBe('25:00');
    expect(formatRemaining(1499)).toBe('24:59');
    expect(formatRemaining(5)).toBe('00:05');
    expect(formatRemaining(0)).toBe('00:00');
    expect(formatRemaining(-20)).toBe('00:00');
    expect(formatRemaining(999999)).toBe('99:59');
    expect(formatRemaining(Number.NaN)).toBe('00:00');
    expect(clampSeconds('90')).toBe(90);
    expect(clampSeconds('x')).toBe(0);
  });

  it('off / 未知阶段保持隐藏', () => {
    for (const phase of ['off', undefined, '', 'bogus']) {
      const p = pomodoroPresentation({ pomodoroPhase: phase, pomodoroRemainingSec: 100, pomodoroTotalSec: 1500, pomodoroRound: 2 });
      expect(p.visible).toBe(false);
      expect(p.key).toBe('');
      expect(p.ariaText).toBe('');
      expect(p.progress).toBe(0);
    }
  });

  it('专注与休息展示文案、轮次、进度和无障碍文本', () => {
    const focus = pomodoroPresentation({ pomodoroPhase: 'focus', pomodoroRemainingSec: 1499, pomodoroTotalSec: 1500, pomodoroRound: 2 });
    expect(focus.visible).toBe(true);
    expect(focus.phase).toBe('focus');
    expect(focus.phaseText).toBe('专注中');
    expect(focus.timeText).toBe('24:59');
    expect(focus.roundText).toBe('第 2 轮');
    expect(focus.progress).toBeCloseTo(1499 / 1500, 6);
    expect(focus.ariaText).toBe('专注中，24:59，第 2 轮');
    expect(focus.key).toBe('focus|24:59|1500|2');

    const rest = pomodoroPresentation({ pomodoroPhase: 'break', pomodoroRemainingSec: 300, pomodoroTotalSec: 300, pomodoroRound: 1 });
    expect(rest.phase).toBe('break');
    expect(rest.phaseText).toBe('休息中');
    expect(rest.timeText).toBe('05:00');
    expect(rest.progress).toBe(1);
    expect(rest.ariaText).toBe('休息中，05:00，第 1 轮');
  });

  it('轮次缺省时不显示，进度夹紧 0..1，总时长 0 时进度为 0', () => {
    const p = pomodoroPresentation({ pomodoroPhase: 'focus', pomodoroRemainingSec: 2000, pomodoroTotalSec: 1500, pomodoroRound: 0 });
    expect(p.roundText).toBe('');
    expect(p.progress).toBe(1);
    expect(p.ariaText).toBe('专注中，33:20');
    expect(pomodoroPresentation({ pomodoroPhase: 'focus', pomodoroRemainingSec: 60, pomodoroTotalSec: 0 }).progress).toBe(0);
  });
});
