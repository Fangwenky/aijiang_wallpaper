import type { CharacterAnchor, CharacterCanvas, LayoutInfo } from './types';

export function clamp(v: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, v));
}

export interface LayoutOptions {
  /** 角色在待机画面中的相对位置：默认靠右下（桌面右下角） */
  placement?: 'bottom-right' | 'bottom-left' | 'bottom-center';
  heightBase?: number;
}

/** 按视口尺寸计算角色的 CSS 像素包围盒（画布坐标系为 canvas.width × canvas.height）。 */
export function computeLayout(
  viewportW: number,
  viewportH: number,
  canvas: CharacterCanvas,
  anchor: CharacterAnchor,
  layout = 'default',
): LayoutInfo {
  const s = clamp(Math.min(viewportW, viewportH) / 900, 0.55, 1.15);
  const displayH = 520 * s;
  const width = (displayH * canvas.width) / canvas.height;
  const height = displayH;
  const marginX = Math.min(96, viewportW * 0.09);
  const groundY = viewportH - Math.min(130, viewportH * 0.13);
  let cx = viewportW * 0.76;
  if (layout === 'left') cx = marginX + width * anchor.x;
  else if (layout === 'center') cx = viewportW / 2;
  let left = Math.round(cx - width * anchor.x);
  let top = Math.round(groundY - height * anchor.y);
  left = Math.round(clamp(left, 0, Math.max(0, viewportW - width)));
  top = Math.round(clamp(top, 0, Math.max(0, viewportH - height)));
  return {
    left,
    top,
    width: Math.round(width),
    height: Math.round(height),
    scale: width / canvas.width,
    canvasW: canvas.width,
    canvasH: canvas.height,
    viewportW,
    viewportH,
  };
}
