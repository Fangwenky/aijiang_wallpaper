import { describe, expect, it } from 'vitest';
import { accentSpec, applyThemeAccent, parseHexColor } from '../src/visual/theme';
import { MOTION, levelUpRatio, levelUpXpText } from '../src/visual/feedback';
import { cleanBubbleText } from '../src/bubble/ui';

describe('theme accent tokens', () => {
  it('parses #RRGGBB with or without hash and rejects invalid input', () => {
    expect(parseHexColor('#6ee7d3')).toEqual({ r: 110, g: 231, b: 211, hex: '#6EE7D3' });
    expect(parseHexColor('FF9FB8')).toEqual({ r: 255, g: 159, b: 184, hex: '#FF9FB8' });
    expect(parseHexColor('#abc')).toBeNull();
    expect(parseHexColor('red')).toBeNull();
    expect(parseHexColor(undefined)).toBeNull();
  });

  it('derives design token variables for aurora and sakura', () => {
    const aurora = accentSpec('#6EE7D3');
    expect(aurora).not.toBeNull();
    expect(aurora!.accent).toBe('#6EE7D3');
    expect(aurora!.soft).toBe('rgba(110, 231, 211, 0.15)');
    expect(aurora!.glow).toBe('rgba(110, 231, 211, 0.28)');
    expect(aurora!.border).toBe('rgba(110, 231, 211, 0.45)');
    expect(aurora!.gradient).toBe('linear-gradient(135deg, #58E6C8 0%, #6FA8FF 100%)');
    const sakura = accentSpec('#FF9FB8');
    expect(sakura!.gradient).toBe('linear-gradient(135deg, #FF9FB8 0%, #FFD6A5 100%)');
    expect(sakura!.glow).toBe('rgba(255, 159, 184, 0.28)');
  });

  it('builds a derived gradient for unknown custom accents and ignores invalid ones', () => {
    const custom = accentSpec('#336699');
    expect(custom).not.toBeNull();
    expect(custom!.accent).toBe('#336699');
    expect(custom!.gradient).toContain('linear-gradient(135deg, #336699 0%, #');
    expect(accentSpec('not-a-color')).toBeNull();
  });

  it('applyThemeAccent writes CSS variables to a root element and returns null for invalid colors', () => {
    const written: Record<string, string> = {};
    const root = {
      style: { setProperty: (k: string, v: string) => { written[k] = v; } },
      dataset: {} as Record<string, string>,
    } as unknown as HTMLElement;
    const spec = applyThemeAccent('#ff9fb8', root);
    expect(spec?.accent).toBe('#FF9FB8');
    expect(written['--accent']).toBe('#FF9FB8');
    expect(written['--accent-soft']).toBe('rgba(255, 159, 184, 0.15)');
    expect(written['--accent-glow']).toBe('rgba(255, 159, 184, 0.28)');
    expect(written['--accent-border']).toBe('rgba(255, 159, 184, 0.45)');
    expect(written['--accent-gradient']).toContain('#FF9FB8');
    expect(applyThemeAccent('bad', root)).toBeNull();
  });
});

describe('visual motion spec and level-up card', () => {
  it('locks design timing tokens', () => {
    expect(MOTION.bubbleInMs).toBe(180);
    expect(MOTION.bubbleOutMs).toBe(140);
    expect(MOTION.hudInMs).toBe(200);
    expect(MOTION.hudOutMs).toBe(180);
    expect(MOTION.hudColorMs).toBe(160);
    expect(MOTION.levelUpInMs).toBe(240);
    expect(MOTION.levelUpStayMs).toBe(2800);
    expect(MOTION.levelUpOutMs).toBe(200);
    expect(MOTION.heartMs).toBe(700);
    expect(MOTION.gainMs).toBe(600);
    expect(MOTION.maxHeartsPerClick).toBe(3);
    expect(MOTION.agentBubbleDelayMs).toBe(120);
    expect(MOTION.levelUpBubbleDelayMs).toBe(1200);
  });

  it('clamps level-up progress ratio and formats XP text', () => {
    expect(levelUpRatio(40, 100)).toBe(0.4);
    expect(levelUpRatio(0, 60)).toBe(0);
    expect(levelUpRatio(120, 100)).toBe(1);
    expect(levelUpRatio(-5, 100)).toBe(0);
    expect(levelUpRatio(10, 0)).toBeCloseTo(0.167, 2); // 0 视为缺失，回到默认 60
    expect(levelUpRatio('x', undefined)).toBe(0);
    expect(levelUpXpText(40, 100)).toBe('40 / 100 XP');
    expect(levelUpXpText(undefined, undefined)).toBe('0 / 60 XP');
  });

  it('cleans bubble text while keeping wrapping newlines', () => {
    expect(cleanBubbleText('  hi\r\nthere  ')).toBe('hi\nthere');
    expect(cleanBubbleText(undefined)).toBe('');
    expect(cleanBubbleText('a'.repeat(500), 10)).toBe('aaaaaaaaaa');
  });
});
