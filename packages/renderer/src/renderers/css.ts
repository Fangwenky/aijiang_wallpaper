import type { FrameState, CharacterLayer, CharacterPack, LayoutInfo, RendererConfig } from '../types';
import { computeLayerTransform } from '../character/motion';
import { imageFor, layerVariantRel, type ImageMap } from '../character/pack';
import type { StageRenderer } from './common';

interface LayerEl {
  layer: CharacterLayer;
  el: HTMLDivElement;
  imgs: HTMLImageElement[];
  variants: string[];
  /** 当前显示变体（'closed' / 默认） */
  closed: boolean;
  lastTransform: string;
}

/**
 * CSS 合成后端：分层 PNG 作为独立合成层，由 GPU 合成器处理 transform/opacity，
 * 每帧只更新极少量样式属性，不触发 canvas 重绘或 WebGL 呈现。针对 WKWebView
 * WebGL 呈现链路约 11% 的固定 CPU 开销而设计的默认低开销后端。
 */
export class CssRenderer implements StageRenderer {
  readonly kind = 'css' as const;
  readonly backendInfo: Record<string, unknown> = { backend: 'css-compositor' };
  private box!: HTMLDivElement;
  private rootEl!: HTMLDivElement;
  private layerEls: LayerEl[] = [];
  private lastRootTransform = '';
  private scale = 1;
  private anchorPxX = 0;
  private anchorPxY = 0;

  constructor(
    private readonly pack: CharacterPack,
    private readonly config: RendererConfig,
    private readonly images: ImageMap,
    private readonly packBase: string,
    private readonly layout: LayoutInfo,
  ) {}

  async mount(host: HTMLElement): Promise<void> {
    const canvas = this.pack.canvas;
    const anchor = this.pack.anchor;
    this.scale = this.layout.width / canvas.width;
    this.anchorPxX = anchor.x * canvas.width * this.scale;
    this.anchorPxY = anchor.y * canvas.height * this.scale;
    const box = document.createElement('div');
    box.className = 'character-box';
    box.style.left = `${this.layout.left}px`;
    box.style.top = `${this.layout.top}px`;
    box.style.width = `${this.layout.width}px`;
    box.style.height = `${this.layout.height}px`;
    const root = document.createElement('div');
    root.className = 'character-root';
    root.style.transformOrigin = `${anchor.x * 100}% ${anchor.y * 100}%`;
    box.appendChild(root);
    for (const layer of this.pack.layers) {
      const el = document.createElement('div');
      el.className = 'layer';
      el.dataset.layerId = layer.id;
      const variantNames = layer.variants ? Object.keys(layer.variants) : ['default'];
      const imgs: HTMLImageElement[] = [];
      for (const name of variantNames) {
        const rel = layerVariantRel(layer, layer.variants ? name : undefined);
        const base = imageFor(this.images, this.packBase, rel);
        const im = document.createElement('img');
        im.src = base.src;
        im.alt = '';
        im.draggable = false;
        const isDefault = layer.variants ? name === (layer.defaultVariant ?? variantNames[0]) : true;
        im.style.opacity = isDefault ? '1' : '0';
        el.appendChild(im);
        imgs.push(im);
      }
      const m = layer.motion ?? {};
      if ((m.breathe ?? 0) !== 0 || (m.sway ?? 0) !== 0) el.style.willChange = 'transform';
      if (layer.variants) imgs[0]!.style.willChange = 'opacity';
      el.style.zIndex = String(layer.z);
      el.style.transformOrigin = `${anchor.x * 100}% ${anchor.y * 100}%`;
      const off = layer.offset ?? { x: 0, y: 0 };
      el.style.transform = `translate(${(off.x * this.scale).toFixed(2)}px, ${(off.y * this.scale).toFixed(2)}px)`;
      root.appendChild(el);
      this.layerEls.push({ layer, el, imgs, variants: variantNames, closed: false, lastTransform: '' });
    }
    host.appendChild(box);
    this.box = box;
    this.rootEl = root;
  }

  render(frame: FrameState): void {
    const pose = frame.pose;
    const scale = this.scale;
    const rootTransform = `translate(0px, ${(-pose.hop * scale).toFixed(2)}px) scale(${(1 + pose.squash * 0.6).toFixed(4)}, ${(1 - pose.squash).toFixed(4)})`;
    if (rootTransform !== this.lastRootTransform) {
      this.rootEl.style.transform = rootTransform;
      this.lastRootTransform = rootTransform;
    }
    for (const item of this.layerEls) {
      const tr = computeLayerTransform(item.layer, pose, this.pack.motions, scale);
      const off = item.layer.offset ?? { x: 0, y: 0 };
      const t = `translate(${(tr.tx + off.x * scale).toFixed(2)}px, ${(tr.ty + off.y * scale).toFixed(2)}px) rotate(${tr.rotDeg.toFixed(3)}deg) scale(1, ${tr.scaleY.toFixed(4)})`;
      if (t !== item.lastTransform) {
        item.el.style.transform = t;
        item.lastTransform = t;
      }
      if (item.layer.motion?.blink === true && item.variants.includes('closed')) {
        if (item.closed !== frame.blinkClosed) {
          item.closed = frame.blinkClosed;
          const defaultName = item.layer.defaultVariant ?? item.variants[0]!;
          const want = frame.blinkClosed ? 'closed' : defaultName;
          for (let i = 0; i < item.variants.length; i++) {
            item.imgs[i]!.style.opacity = item.variants[i] === want ? '1' : '0';
          }
        }
      }
    }
  }

  destroy(): void {
    this.box?.remove();
    this.layerEls = [];
  }
}
