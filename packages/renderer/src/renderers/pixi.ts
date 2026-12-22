import type { CharacterPack, FrameState, LayoutInfo, RendererConfig } from '../types';
import { computeLayerTransform } from '../character/motion';
import { imageFor, layerVariantRel, type ImageMap } from '../character/pack';
import type { StageRenderer } from './common';
import type { Application, Container, Sprite } from 'pixi.js';

interface LayerSprite {
  layer: CharacterPack['layers'][number];
  sprite: Sprite;
  open: import('pixi.js').Texture;
  closed: import('pixi.js').Texture | null;
  closedShown: boolean;
}

/** PixiJS WebGL 后端（v0.1 兼容路径；默认后端选择见 ADR-0003 实测）。 */
export class PixiRenderer implements StageRenderer {
  readonly kind = 'pixi' as const;
  readonly backendInfo: Record<string, unknown>;
  private app: Application | null = null;
  private root: Container | null = null;
  private sprites: LayerSprite[] = [];
  private anchorPxX = 0;
  private anchorPxY = 0;
  private pxScale = 1;
  private resolution: number;

  constructor(
    private readonly pack: CharacterPack,
    private readonly config: RendererConfig,
    private readonly images: ImageMap,
    private readonly packBase: string,
    private readonly layout: LayoutInfo,
  ) {
    this.resolution = config.pixiResolution ?? Math.min(window.devicePixelRatio || 1, 2);
    this.backendInfo = { backend: 'pixi-webgl', resolution: this.resolution };
  }

  async mount(host: HTMLElement): Promise<void> {
    // PixiJS 8 默认用 new Function 生成 uniform 同步代码；导入该模块切换为纯静态 polyfill，无需 CSP unsafe-eval。
    await import('pixi.js/unsafe-eval');
    const PIXI = await import('pixi.js');
    const app = new PIXI.Application();
    await app.init({
      width: this.layout.width,
      height: this.layout.height,
      backgroundAlpha: 0,
      antialias: false,
      resolution: this.resolution,
      autoDensity: true,
      preference: 'webgl',
      autoStart: false,
      powerPreference: 'low-power',
      preserveDrawingBuffer: false,
    });
    this.app = app;
    const cv = app.canvas;
    cv.className = 'character-box stage-canvas';
    cv.style.left = `${this.layout.left}px`;
    cv.style.top = `${this.layout.top}px`;
    cv.style.width = `${this.layout.width}px`;
    cv.style.height = `${this.layout.height}px`;
    host.appendChild(cv);
    const canvas = this.pack.canvas;
    this.pxScale = this.layout.width / canvas.width;
    this.anchorPxX = this.pack.anchor.x * canvas.width;
    this.anchorPxY = this.pack.anchor.y * canvas.height;
    const world = new PIXI.Container();
    world.scale.set(this.pxScale);
    app.stage.addChild(world);
    const root = new PIXI.Container();
    root.position.set(this.anchorPxX, this.anchorPxY);
    world.addChild(root);
    for (const layer of this.pack.layers) {
      const openRel = layerVariantRel(layer);
      const openImg = imageFor(this.images, this.packBase, openRel);
      const openTex = PIXI.Texture.from(openImg);
      let closedTex = null;
      if (layer.variants && 'closed' in layer.variants) {
        closedTex = PIXI.Texture.from(imageFor(this.images, this.packBase, layer.variants.closed!));
      }
      const sprite = new PIXI.Sprite(openTex);
      sprite.pivot.set(this.anchorPxX, this.anchorPxY);
      sprite.position.set(0, 0);
      root.addChild(sprite);
      this.sprites.push({ layer, sprite, open: openTex, closed: closedTex, closedShown: false });
    }
    this.root = root;
    const gl = (app.renderer as unknown as { gl?: WebGL2RenderingContext }).gl;
    if (gl) {
      const ext = gl.getExtension('WEBGL_debug_renderer_info');
      this.backendInfo.renderer = ext ? gl.getParameter(ext.UNMASKED_RENDERER_WEBGL) : gl.getParameter(gl.RENDERER);
      this.backendInfo.version = gl.getParameter(gl.VERSION);
    }
  }

  render(frame: FrameState): void {
    const app = this.app;
    const root = this.root;
    if (!app || !root) return;
    const pose = frame.pose;
    root.position.set(this.anchorPxX, this.anchorPxY - pose.hop);
    root.scale.set(1 + pose.squash * 0.6, 1 - pose.squash);
    for (const item of this.sprites) {
      const tr = computeLayerTransform(item.layer, pose, this.pack.motions, 1);
      const off = item.layer.offset ?? { x: 0, y: 0 };
      item.sprite.position.set(tr.tx + off.x, tr.ty + off.y);
      item.sprite.rotation = (tr.rotDeg * Math.PI) / 180;
      item.sprite.scale.set(1, tr.scaleY);
      if (item.closed) {
        const wantClosed = frame.blinkClosed;
        if (wantClosed !== item.closedShown) {
          item.closedShown = wantClosed;
          item.sprite.texture = wantClosed ? item.closed : item.open;
        }
      }
    }
    app.renderer.render(app.stage);
  }

  destroy(): void {
    try {
      this.app?.destroy(true, { children: true });
    } catch {
      /* ignore */
    }
    this.app = null;
    this.root = null;
    this.sprites = [];
  }
}
