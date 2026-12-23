import type { ClipSpec, FrameState, CharacterLayer, CharacterPack, LayoutInfo, RendererConfig } from '../types';
import { computeLayerTransform } from '../character/motion';
import { expressionFor, resolveLayerVisual } from '../character/expression';
import { createSpringState, kickSpring, sheetFrameAt, springTargetDeg, stepSpring, type SpringState } from '../character/physics';
import { imageFor, layerVariantRel, resolveAssetUrl, type ImageMap } from '../character/pack';
import type { StageRenderer } from './common';

interface LayerEl {
  layer: CharacterLayer;
  el: HTMLDivElement;
  imgs: HTMLImageElement[];
  variants: string[];
  hasVariants: boolean;
  baseVariant: string;
  lastVariant: string;
  lastTransform: string;
  lastOpacity: string;
  spring: SpringState | null;
}

interface ClipEl {
  name: string;
  spec: ClipSpec;
  el: HTMLImageElement | HTMLDivElement;
  visible: boolean;
  lastPos: string;
  boxW: number;
  boxH: number;
}

/**
 * CSS 合成后端：分层 PNG 作为独立合成层，由 GPU 合成器处理 transform/opacity，
 * 每帧只更新极少量样式属性，不触发 canvas 重绘或 WebGL 呈现。针对 WKWebView
 * WebGL 呈现链路约 11% 的固定 CPU 开销而设计的默认低开销后端。
 *
 * v2 动态角色包（ADR-0013）：
 * - 表情：按层覆盖 opacity / 位移 / 旋转 / 缩放 / 变体（只改样式，GPU 合成）；
 * - 弹簧物理：头发 / 头饰 / 裙摆等图层围绕 pivot 做阻尼摆动，点击注入冲击；
 * - 动态片段：带动画 WebP 或精灵表按状态切换，片段激活时替代分层显示。
 */
export class CssRenderer implements StageRenderer {
  readonly kind = 'css' as const;
  readonly backendInfo: Record<string, unknown> = { backend: 'css-compositor' };
  private box!: HTMLDivElement;
  private rootEl!: HTMLDivElement;
  private layerEls: LayerEl[] = [];
  private clipEls: ClipEl[] = [];
  private lastRootTransform = '';
  private scale = 1;
  private anchorPxX = 0;
  private anchorPxY = 0;
  private isDynamic = false;
  private lastNowMs: number | null = null;
  private lastClickActive = false;
  private activeClip: string | undefined;
  private clipStartMs = 0;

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
    this.isDynamic = Boolean(this.pack.dynamic);
    this.backendInfo.dynamic = this.isDynamic;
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
    root.className = this.isDynamic ? 'character-root dynamic' : 'character-root';
    root.style.transformOrigin = `${anchor.x * 100}% ${anchor.y * 100}%`;
    box.appendChild(root);
    for (const layer of this.pack.layers) {
      const el = document.createElement('div');
      el.className = 'layer';
      el.dataset.layerId = layer.id;
      const variantNames = layer.variants ? Object.keys(layer.variants) : ['default'];
      const hasVariants = Boolean(layer.variants);
      const baseVariant = hasVariants ? (layer.defaultVariant ?? variantNames[0]!) : '';
      const imgs: HTMLImageElement[] = [];
      for (const name of variantNames) {
        const rel = layerVariantRel(layer, hasVariants ? name : undefined);
        const base = imageFor(this.images, this.packBase, rel);
        const im = document.createElement('img');
        im.src = base.src;
        im.alt = '';
        im.draggable = false;
        const isDefault = hasVariants ? name === baseVariant : true;
        im.style.opacity = isDefault ? '1' : '0';
        el.appendChild(im);
        imgs.push(im);
      }
      const m = layer.motion ?? {};
      if ((m.breathe ?? 0) !== 0 || (m.sway ?? 0) !== 0 || layer.spring) el.style.willChange = 'transform';
      if (hasVariants || this.isDynamic) imgs[0]!.style.willChange = 'opacity';
      el.style.zIndex = String(layer.z);
      const pivot = layer.pivot ?? { x: anchor.x, y: anchor.y };
      el.style.transformOrigin = `${pivot.x * 100}% ${pivot.y * 100}%`;
      const off = layer.offset ?? { x: 0, y: 0 };
      el.style.transform = `translate(${(off.x * this.scale).toFixed(2)}px, ${(off.y * this.scale).toFixed(2)}px)`;
      if (this.isDynamic) {
        el.style.opacity = String(layer.opacity ?? 1);
      }
      root.appendChild(el);
      this.layerEls.push({
        layer,
        el,
        imgs,
        variants: variantNames,
        hasVariants,
        baseVariant,
        lastVariant: baseVariant,
        lastTransform: '',
        lastOpacity: String(layer.opacity ?? 1),
        spring: layer.spring ? createSpringState() : null,
      });
    }
    this.mountClips(root);
    host.appendChild(box);
    this.box = box;
    this.rootEl = root;
  }

  /** 挂载动态片段元素（默认隐藏；由 render 按当前状态激活）。 */
  private mountClips(root: HTMLDivElement): void {
    const clips = this.pack.dynamic?.clips;
    if (!clips) return;
    const boxW = this.layout.width;
    const boxH = this.layout.height;
    for (const [name, spec] of Object.entries(clips)) {
      const b = spec.box ?? { x: 0, y: 0, w: 1, h: 1 };
      const left = b.x * boxW;
      const top = b.y * boxH;
      const w = b.w * boxW;
      const h = b.h * boxH;
      if (spec.type === 'image') {
        const im = document.createElement('img');
        im.className = 'clip clip-image';
        im.dataset.clip = name;
        im.alt = '';
        im.draggable = false;
        im.decoding = 'async';
        im.src = resolveAssetUrl(this.packBase, spec.src!);
        im.style.left = `${left.toFixed(2)}px`;
        im.style.top = `${top.toFixed(2)}px`;
        im.style.width = `${w.toFixed(2)}px`;
        im.style.height = `${h.toFixed(2)}px`;
        im.style.opacity = String(spec.opacity ?? 1);
        im.style.display = 'none';
        root.appendChild(im);
        this.clipEls.push({ name, spec, el: im, visible: false, lastPos: '', boxW: w, boxH: h });
      } else {
        const div = document.createElement('div');
        div.className = 'clip clip-sheet';
        div.dataset.clip = name;
        const columns = Math.max(1, Math.floor(spec.columns ?? 1));
        const rows = Math.max(1, Math.floor(spec.rows ?? 1));
        const row = spec.row ?? 0;
        div.style.left = `${left.toFixed(2)}px`;
        div.style.top = `${top.toFixed(2)}px`;
        div.style.width = `${w.toFixed(2)}px`;
        div.style.height = `${h.toFixed(2)}px`;
        div.style.backgroundImage = `url("${resolveAssetUrl(this.packBase, spec.sheet!)}")`;
        div.style.backgroundRepeat = 'no-repeat';
        div.style.backgroundSize = `${(columns * w).toFixed(2)}px ${(rows * h).toFixed(2)}px`;
        div.style.backgroundPosition = `0px ${(-row * h).toFixed(2)}px`;
        div.style.opacity = String(spec.opacity ?? 1);
        div.style.display = 'none';
        root.appendChild(div);
        this.clipEls.push({ name, spec, el: div, visible: false, lastPos: '', boxW: w, boxH: h });
      }
    }
  }

  render(frame: FrameState): void {
    const pose = frame.pose;
    const scale = this.scale;
    const now = frame.nowMs;
    const dt = this.lastNowMs === null ? 0 : now - this.lastNowMs;
    this.lastNowMs = now;
    const clickStarted = pose.clickActive && !this.lastClickActive;
    this.lastClickActive = pose.clickActive;
    const rootTransform = `translate(0px, ${(-pose.hop * scale).toFixed(2)}px) scale(${(1 + pose.squash * 0.6).toFixed(4)}, ${(1 - pose.squash).toFixed(4)})`;
    if (rootTransform !== this.lastRootTransform) {
      this.rootEl.style.transform = rootTransform;
      this.lastRootTransform = rootTransform;
    }
    const expr = this.isDynamic ? expressionFor(this.pack, frame.expression) : undefined;
    for (const item of this.layerEls) {
      const tr = computeLayerTransform(item.layer, pose, this.pack.motions, scale);
      const vis = this.isDynamic
        ? resolveLayerVisual(item.layer, expr)
        : { opacity: 1, dx: 0, dy: 0, rot: 0, scaleX: 1, scaleY: 1, variant: undefined as string | undefined };
      let springDeg = 0;
      if (item.spring && item.layer.spring) {
        if (clickStarted) kickSpring(item.spring, -(item.layer.spring.kick ?? 30));
        stepSpring(item.spring, dt, springTargetDeg(item.layer.spring, pose), item.layer.spring);
        springDeg = item.spring.angleDeg;
      }
      const off = item.layer.offset ?? { x: 0, y: 0 };
      const tx = tr.tx + off.x * scale + vis.dx * scale;
      const ty = tr.ty + off.y * scale + vis.dy * scale;
      const rot = tr.rotDeg + vis.rot + springDeg;
      const t = `translate(${tx.toFixed(2)}px, ${ty.toFixed(2)}px) rotate(${rot.toFixed(3)}deg) scale(${vis.scaleX.toFixed(4)}, ${(vis.scaleY * tr.scaleY).toFixed(4)})`;
      if (t !== item.lastTransform) {
        item.el.style.transform = t;
        item.lastTransform = t;
      }
      if (this.isDynamic) {
        const o = vis.opacity.toFixed(3);
        if (o !== item.lastOpacity) {
          item.el.style.opacity = o;
          item.lastOpacity = o;
        }
      }
      if (item.hasVariants) {
        let target = item.baseVariant;
        if (this.isDynamic) {
          if (vis.variant) target = vis.variant;
        } else if (item.layer.motion?.blink === true && frame.blinkClosed && item.variants.includes('closed')) {
          target = 'closed';
        }
        if (target !== item.lastVariant) {
          item.lastVariant = target;
          for (let i = 0; i < item.variants.length; i++) {
            item.imgs[i]!.style.opacity = item.variants[i] === target ? '1' : '0';
          }
        }
      }
    }
    this.renderClip(frame, now);
  }

  private renderClip(frame: FrameState, now: number): void {
    if (this.clipEls.length === 0) return;
    const want = this.isDynamic ? frame.clip : undefined;
    if (want !== this.activeClip) {
      this.activeClip = want;
      this.clipStartMs = now;
      for (const c of this.clipEls) {
        const show = c.name === want;
        if (show !== c.visible) {
          c.visible = show;
          c.el.style.display = show ? 'block' : 'none';
        }
      }
      this.rootEl.classList.toggle('has-clip', Boolean(want));
    }
    if (!this.activeClip) return;
    const c = this.clipEls.find((x) => x.name === this.activeClip);
    if (!c || c.spec.type !== 'sheet') return;
    const f = sheetFrameAt(c.spec, now - this.clipStartMs);
    const pos = `${(-f.col * c.boxW).toFixed(2)}px ${(-f.row * c.boxH).toFixed(2)}px`;
    if (pos !== c.lastPos) {
      (c.el as HTMLDivElement).style.backgroundPosition = pos;
      c.lastPos = pos;
    }
  }

  destroy(): void {
    this.box?.remove();
    this.layerEls = [];
    this.clipEls = [];
    this.activeClip = undefined;
    this.lastNowMs = null;
    this.lastClickActive = false;
  }
}
