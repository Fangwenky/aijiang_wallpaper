export interface AccentSpec {
  accent: string;
  soft: string;
  glow: string;
  border: string;
  gradient: string;
}

export interface ParsedColor {
  r: number;
  g: number;
  b: number;
  hex: string;
}

/** 解析 #RRGGBB（可省略 #）；非法输入返回 null。 */
export function parseHexColor(raw: unknown): ParsedColor | null {
  if (typeof raw !== 'string') return null;
  const s = raw.trim().replace(/^#/, '');
  if (!/^[0-9a-fA-F]{6}$/.test(s)) return null;
  const r = parseInt(s.slice(0, 2), 16);
  const g = parseInt(s.slice(2, 4), 16);
  const b = parseInt(s.slice(4, 6), 16);
  return { r, g, b, hex: `#${s.toUpperCase()}` };
}

function mixWithWhite(c: ParsedColor, amount: number): string {
  const m = (v: number) => Math.round(v + (255 - v) * amount);
  return `#${[m(c.r), m(c.g), m(c.b)].map((v) => v.toString(16).padStart(2, '0')).join('').toUpperCase()}`;
}

/**
 * 设计 token（docs/design/ui-redesign.md §2.1）：主题强调色 + 派生 soft/glow/border/gradient。
 * 极光星夜 #6EE7D3 → 青→蓝渐变；樱色晨曦 #FF9FB8 → 粉→暖杏渐变。
 */
export function accentSpec(raw: unknown): AccentSpec | null {
  const c = parseHexColor(raw);
  if (!c) return null;
  const { r, g, b, hex } = c;
  let gradient: string;
  if (hex === '#FF9FB8') gradient = 'linear-gradient(135deg, #FF9FB8 0%, #FFD6A5 100%)';
  else if (hex === '#6EE7D3') gradient = 'linear-gradient(135deg, #58E6C8 0%, #6FA8FF 100%)';
  else gradient = `linear-gradient(135deg, ${hex} 0%, ${mixWithWhite(c, 0.45)} 100%)`;
  return {
    accent: hex,
    soft: `rgba(${r}, ${g}, ${b}, 0.15)`,
    glow: `rgba(${r}, ${g}, ${b}, 0.28)`,
    border: `rgba(${r}, ${g}, ${b}, 0.45)`,
    gradient,
  };
}

/** 把主题强调色写入 CSS 变量（:root），气泡描边/点缀、HUD、升级卡、爱心随之联动。 */
export function applyThemeAccent(raw: unknown, root?: HTMLElement | null): AccentSpec | null {
  const spec = accentSpec(raw);
  if (!spec) return null;
  const target = root ?? (typeof document !== 'undefined' ? document.documentElement : null);
  if (!target) return spec;
  target.style.setProperty('--accent', spec.accent);
  target.style.setProperty('--accent-soft', spec.soft);
  target.style.setProperty('--accent-glow', spec.glow);
  target.style.setProperty('--accent-border', spec.border);
  target.style.setProperty('--accent-gradient', spec.gradient);
  target.dataset.themeAccent = spec.accent;
  return spec;
}
