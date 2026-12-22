import { describe, expect, it } from 'vitest';
import { computeLayout } from '../src/layout';

describe('computeLayout', () => {
  it('places the character inside a 1512x982 desktop near bottom-right', () => {
    const l = computeLayout(1512, 982, { width: 600, height: 760 }, { x: 0.5, y: 0.947 }, 'default');
    expect(l.left).toBeGreaterThan(700);
    expect(l.left + l.width).toBeLessThanOrEqual(1512);
    expect(l.top).toBeGreaterThan(0);
    expect(l.top + l.height).toBeLessThanOrEqual(982);
    expect(l.scale).toBeCloseTo(l.width / 600);
    expect(l.width).toBeGreaterThan(300);
  });

  it('clamps for small viewports', () => {
    const l = computeLayout(320, 240, { width: 600, height: 760 }, { x: 0.5, y: 0.947 }, 'default');
    expect(l.left).toBeGreaterThanOrEqual(0);
    expect(l.top).toBeGreaterThanOrEqual(0);
    expect(l.width).toBeGreaterThan(0);
  });

  it('scales tall standee art by screen height ratio without overflowing', () => {
    const l = computeLayout(3200, 2000, { width: 2286, height: 4096 }, { x: 0.478, y: 0.985 }, 'default');
    expect(l.height).toBeLessThanOrEqual(2000 * 0.66 + 1);
    expect(l.width).toBeLessThanOrEqual(3200 * 0.4 + 1);
    expect(l.height).toBeGreaterThanOrEqual(2000 * 0.65 - 1);
    expect(l.left).toBeGreaterThan(1600);
    expect(l.left + l.width).toBeLessThanOrEqual(3200);
    expect(l.top).toBeGreaterThan(0);
    expect(l.top + l.height).toBeLessThanOrEqual(2000);
  });

  it('fits wide 4096px setting sheets by width limit and keeps them in bounds', () => {
    const l = computeLayout(3200, 2000, { width: 4096, height: 2975 }, { x: 0.5, y: 0.5 }, 'default');
    expect(l.width).toBeLessThanOrEqual(3200 * 0.4 + 1);
    expect(l.width).toBeGreaterThan(1200);
    expect(l.height).toBeLessThan(2000 * 0.66);
    expect(l.left).toBeGreaterThanOrEqual(0);
    expect(l.left + l.width).toBeLessThanOrEqual(3200);
    expect(l.top).toBeGreaterThanOrEqual(0);
    expect(l.top + l.height).toBeLessThanOrEqual(2000);
  });

  it('keeps chibi three-view wide art from becoming taller than the screen budget', () => {
    const l = computeLayout(3200, 2000, { width: 1536, height: 1024 }, { x: 0.5, y: 0.812 }, 'default');
    expect(l.width).toBeLessThanOrEqual(3200 * 0.4 + 1);
    expect(l.height).toBeCloseTo((l.width * 1024) / 1536, 0);
    expect(l.top + l.height).toBeLessThanOrEqual(2000);
  });
});
