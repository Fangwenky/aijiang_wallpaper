import type { CharacterPack, FrameState, LayoutInfo, RendererConfig } from '../types';
import { computeLayerTransform, type LayerTransform } from '../character/motion';
import { imageFor, layerVariantRel, type ImageMap } from '../character/pack';
import type { StageRenderer } from './common';

interface LayerDraw {
  layer: CharacterPack['layers'][number];
  open: HTMLImageElement;
  closed: HTMLImageElement | null;
}

/** Canvas2D 后端：纯 2D 绘制分层图（作为 PixiJS WebGL 的对照/回退后端）。 */
export class CanvasRenderer implements StageRenderer {
  readonly kind = 'canvas' as const;
  readonly backendInfo: Record<string, unknown>;
  private canvas!: HTMLCanvasElement;
  private ctx!: CanvasRenderingContext2D;
  private layers: LayerDraw[] = [];
  private scale = 1;
  private anchorPxX = 0;
  private anchorPxY = 0;
  private dprEff = 1;

  constructor(
    private readonly pack: CharacterPack,
    private readonly config: RendererConfig,
    private readonly images: ImageMap,
    private readonly packBase: string,
    private readonly layout: LayoutInfo,
  ) {
    this.dprEff = config.canvasResolution ?? Math.min(window.devicePixelRatio || 1, 2);
    this.backendInfo = { backend: 'canvas2d', resolution: this.dprEff };
  }

  async mount(host: HTMLElement): Promise<void> {
    const cv = document.createElement('canvas');
    cv.className = 'character-box stage-canvas';
    this.canvas = cv;
    const ctx = cv.getContext('2d', { alpha: true });
    if (!ctx) throw new Error('无法创建 Canvas2D 上下文');
    this.ctx = ctx;
    this.layoutCanvas();
    host.appendChild(cv);
    const anchor = this.pack.anchor;
    const canvas = this.pack.canvas;
    this.scale = this.layout.width / canvas.width;
    this.anchorPxX = anchor.x * canvas.width * this.scale;
    this.anchorPxY = anchor.y * canvas.height * this.scale;
    for (const layer of this.pack.layers) {
      const openRel = layerVariantRel(layer);
      const open = imageFor(this.images, this.packBase, openRel);
      let closed: HTMLImageElement | null = null;
      if (layer.variants && 'closed' in layer.variants) {
        closed = imageFor(this.images, this.packBase, layer.variants.closed!);
      }
      this.layers.push({ layer, open, closed });
    }
  }

  private layoutCanvas(): void {
    const cv = this.canvas;
    cv.style.left = `${this.layout.left}px`;
    cv.style.top = `${this.layout.top}px`;
    cv.style.width = `${this.layout.width}px`;
    cv.style.height = `${this.layout.height}px`;
    cv.width = Math.max(1, Math.round(this.layout.width * this.dprEff));
    cv.height = Math.max(1, Math.round(this.layout.height * this.dprEff));
  }

  render(frame: FrameState): void {
    const ctx = this.ctx;
    const W = this.layout.width;
    const H = this.layout.height;
    const s = this.scale;
    const pose = frame.pose;
    ctx.setTransform(this.dprEff, 0, 0, this.dprEff, 0, 0);
    ctx.clearRect(0, 0, W, H);
    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'low';
    ctx.save();
    ctx.translate(this.anchorPxX, this.anchorPxY - pose.hop * s);
    ctx.scale(1 + pose.squash * 0.6, 1 - pose.squash);
    const canvasW = this.pack.canvas.width * s;
    const canvasH = this.pack.canvas.height * s;
    for (const item of this.layers) {
      const tr: LayerTransform = computeLayerTransform(item.layer, pose, this.pack.motions, s);
      const off = item.layer.offset ?? { x: 0, y: 0 };
      const img = frame.blinkClosed && item.closed ? item.closed : item.open;
      ctx.save();
      ctx.translate(tr.tx + off.x * s, tr.ty + off.y * s);
      ctx.rotate((tr.rotDeg * Math.PI) / 180);
      ctx.scale(1, tr.scaleY);
      ctx.drawImage(img, -this.anchorPxX, -this.anchorPxY, canvasW, canvasH);
      ctx.restore();
    }
    ctx.restore();
  }

  destroy(): void {
    this.canvas?.remove();
    this.layers = [];
  }
}
