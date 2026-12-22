import type { CharacterPack, LayoutInfo, RendererConfig, RendererKind, RendererSetting } from '../types';
import type { ImageMap } from '../character/pack';
import type { StageRenderer } from './common';
import { CssRenderer } from './css';
import { CanvasRenderer } from './canvas';
import { PixiRenderer } from './pixi';

/**
 * 'auto' 的默认后端：经 v0.1 迭代 1 实测后选定（见 docs/adr/0003-renderer-backend-and-perf.md）。
 * 分层 PNG 参数动画默认走 CSS 合成后端；PixiJS WebGL 仍作为可选后端保留（--renderer pixi）。
 */
export const AUTO_BACKEND: RendererKind = 'css';

export function resolveBackend(setting: RendererSetting): RendererKind {
  return setting === 'auto' ? AUTO_BACKEND : setting;
}

export function createRenderer(
  kind: RendererKind,
  pack: CharacterPack,
  config: RendererConfig,
  images: ImageMap,
  packBase: string,
  layout: LayoutInfo,
): StageRenderer {
  switch (kind) {
    case 'css':
      return new CssRenderer(pack, config, images, packBase, layout);
    case 'canvas':
      return new CanvasRenderer(pack, config, images, packBase, layout);
    case 'pixi':
      return new PixiRenderer(pack, config, images, packBase, layout);
    default: {
      const never: never = kind;
      throw new Error(`未知渲染后端: ${String(never)}`);
    }
  }
}
