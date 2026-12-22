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
});
