import type { CharacterAnchor, CharacterCanvas, LayoutInfo } from './types';

export function clamp(v: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, v));
}

export interface LayoutOptions {
  /** 角色在待机画面中的相对位置：默认靠右下（桌面右下角） */
  placement?: 'bottom-right' | 'bottom-left' | 'bottom-center';
  heightBase?: number;
}

/**
 * 显示规则（ADR-0007，适配大立绘 / 设定板 / Q 版与屏幕尺寸无关）：
 * - 高不超过视口高度的 66%，宽不超过视口宽度的 40%，两者同时约束；
 * - 大立绘（2286×4096 等竖图）由高度上限决定，宽设定板（4096 宽）与 Q 版横图由宽度上限决定，不会撑爆画面；
 * - 默认锚点落在屏幕横向 78%、地面线（距底 7.5% 屏高，上限 150px）处，再按包内 anchor 换算左上角并夹在安全边距内。
 */
export function computeLayout(
  viewportW: number,
  viewportH: number,
  canvas: CharacterCanvas,
  anchor: CharacterAnchor,
  layout = 'default',
): LayoutInfo {
  const aspect = canvas.width / canvas.height;
  const maxH = viewportH * 0.66;
  const maxW = viewportW * 0.4;
  let height = maxH;
  let width = height * aspect;
  if (width > maxW) {
    width = maxW;
    height = width / aspect;
  }
  const marginX = Math.min(96, viewportW * 0.09);
  const bottomMargin = Math.min(48, viewportH * 0.03);
  const topMargin = Math.min(48, viewportH * 0.03);
  const groundY = viewportH - Math.min(150, viewportH * 0.075);
  let cx = viewportW * 0.78;
  if (layout === 'left') cx = marginX + width * anchor.x;
  else if (layout === 'center') cx = viewportW / 2;
  let left = Math.round(cx - width * anchor.x);
  let top = Math.round(groundY - height * anchor.y);
  left = Math.round(clamp(left, 0, Math.max(0, viewportW - width)));
  const maxTop = Math.max(topMargin, viewportH - height - bottomMargin);
  top = Math.round(clamp(top, topMargin, maxTop));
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
