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
  /** 图片/背景源是否已挂载（挂起与非激活片段不保留源，避免后台解码动画 WebP） */
  sourceApplied: boolean;
  /** 图片资源是否已可显示（onload 或 complete）；用于恢复时先显示 poster 再无缝切回片段 */
  ready: boolean;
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
  private suspended = false;
  private decodeEnabled = true;
  private clipOnLoad: (() => void) | null = null;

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
        // 延迟挂载 src：只有当前激活片段且未挂起时才加载，避免 12 个动画 WebP 常驻解码
        im.style.left = `${left.toFixed(2)}px`;
        im.style.top = `${top.toFixed(2)}px`;
        im.style.width = `${w.toFixed(2)}px`;
        im.style.height = `${h.toFixed(2)}px`;
        im.style.opacity = String(spec.opacity ?? 1);
        im.style.display = 'none';
        root.appendChild(im);
        this.clipEls.push({ name, spec, el: im, visible: false, lastPos: '', boxW: w, boxH: h, sourceApplied: false, ready: false });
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
        div.style.backgroundRepeat = 'no-repeat';
        div.style.backgroundSize = `${(columns * w).toFixed(2)}px ${(rows * h).toFixed(2)}px`;
        div.style.backgroundPosition = `0px ${(-row * h).toFixed(2)}px`;
        div.style.opacity = String(spec.opacity ?? 1);
        div.style.display = 'none';
        root.appendChild(div);
        this.clipEls.push({ name, spec, el: div, visible: false, lastPos: '', boxW: w, boxH: h, sourceApplied: false, ready: true });
      }
    }
  }

  /** 挂起（0fps：锁屏/遮挡/空闲/暂停/电池）：停止片段解码与合成层动画，只保留静态 poster 画面。 */
  setSuspended(suspended: boolean): void {
    if (this.suspended === suspended) return;
    this.suspended = suspended;
    this.rootEl.classList.toggle('suspended', suspended);
    if (suspended) {
      this.releaseClipSource();
      if (this.activeClip) this.rootEl.classList.remove('has-clip');
    } else {
      for (const c of this.clipEls) c.ready = c.spec.type === 'sheet';
    }
  }

  /** 自适应预算 L4：关闭动态片段解码，改用静态 poster + 呼吸/摆动变换。 */
  setClipDecodeEnabled(enabled: boolean): void {
    if (this.decodeEnabled === enabled) return;
    this.decodeEnabled = enabled;
    if (!enabled) {
      this.releaseClipSource();
      if (this.activeClip) this.rootEl.classList.remove('has-clip');
    } else if (!this.suspended) {
      for (const c of this.clipEls) c.ready = c.spec.type === 'sheet';
    }
  }

  private releaseClipSource(): void {
    if (this.clipOnLoad) {
      this.clipOnLoad = null;
    }
    for (const c of this.clipEls) {
      if (c.spec.type === 'image') {
        const im = c.el as HTMLImageElement;
        if (c.sourceApplied) {
          im.onload = null;
          im.removeAttribute('src');
          c.sourceApplied = false;
        }
        c.ready = false;
      } else {
        (c.el as HTMLDivElement).style.backgroundImage = '';
        c.sourceApplied = false;
      }
      c.visible = false;
      c.el.style.display = 'none';
    }
  }

  render(frame: FrameState): void {
    const pose = frame.pose;
    const scale = this.scale;
    const now = frame.nowMs;
    const rawDt = this.lastNowMs === null ? 0 : now - this.lastNowMs;
    // 恢复/长暂停后限制 dt，避免弹簧物理跳变
    const dt = this.suspended ? 0 : Math.min(100, Math.max(0, rawDt));
    this.lastNowMs = now;
    const clickStarted = pose.clickActive && !this.lastClickActive;
    this.lastClickActive = pose.clickActive;
    const rootTransform = `translate(0px, ${(-pose.hop * scale).toFixed(2)}px) scale(${(1 + pose.squash * 0.6).toFixed(4)}, ${(1 - pose.squash).toFixed(4)})`;
    if (rootTransform !== this.lastRootTransform) {
      this.rootEl.style.transform = rootTransform;
      this.lastRootTransform = rootTransform;
    }
    const expr = this.isDynamic ? expressionFor(this.pack, frame.expression) : undefined;
    // 片段激活时静态图层被 visibility:hidden；跳过其逐帧样式计算（poster 层无需在后台刷新）
    const clipActive = this.clipActiveNow();
    if (!clipActive) {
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
    }
    this.renderClip(frame, now);
  }

  private clipActiveNow(): boolean {
    return Boolean(this.activeClip) && this.rootEl.classList.contains('has-clip');
  }

  private renderClip(frame: FrameState, now: number): void {
    if (this.clipEls.length === 0) return;
    const want = this.isDynamic ? frame.clip : undefined;
    const canDecode = !this.suspended && this.decodeEnabled;
    if (!canDecode) {
      if (this.rootEl.classList.contains('has-clip')) {
        this.activeClip = want;
        this.rootEl.classList.remove('has-clip');
      } else {
        this.activeClip = want;
      }
      return;
    }
    if (want !== this.activeClip) {
      this.activeClip = want;
      this.clipStartMs = now;
      this.releaseClipSource();
      this.rootEl.classList.remove('has-clip');
      if (want) this.activateClip(want);
    } else if (want && !this.clipEls.find((x) => x.name === want)?.visible) {
      // 从挂起/关闭解码恢复，或新挂载：重新激活当前片段
      this.releaseClipSource();
      this.activateClip(want);
    }
    if (!this.activeClip) return;
    const c = this.clipEls.find((x) => x.name === this.activeClip);
    if (!c) return;
    if (c.spec.type === 'sheet') {
      if (!this.rootEl.classList.contains('has-clip')) this.rootEl.classList.add('has-clip');
      const f = sheetFrameAt(c.spec, now - this.clipStartMs);
      const pos = `${(-f.col * c.boxW).toFixed(2)}px ${(-f.row * c.boxH).toFixed(2)}px`;
      if (pos !== c.lastPos) {
        (c.el as HTMLDivElement).style.backgroundPosition = pos;
        c.lastPos = pos;
      }
    }
  }

  /** 激活单个片段：按需挂载源；图片等 onload 后再隐藏 poster，避免恢复闪烁。 */
  private activateClip(name: string): void {
    const c = this.clipEls.find((x) => x.name === name);
    if (!c) return;
    const show = () => {
      if (this.suspended || !this.decodeEnabled || this.activeClip !== c.name) return;
      if (!c.visible) {
        c.visible = true;
        c.el.style.display = 'block';
      }
      if (c.ready) this.rootEl.classList.add('has-clip');
    };
    if (c.spec.type === 'image') {
      const im = c.el as HTMLImageElement;
      if (!c.sourceApplied) {
        c.ready = false;
        c.sourceApplied = true;
        im.onload = () => {
          im.onload = null;
          c.ready = true;
          if (this.activeClip === c.name) show();
        };
        im.src = resolveAssetUrl(this.packBase, c.spec.src!);
        if (im.complete && im.naturalWidth > 0) {
          c.ready = true;
        }
      }
      show();
    } else {
      const div = c.el as HTMLDivElement;
      if (!c.sourceApplied) {
        const columns = Math.max(1, Math.floor(c.spec.columns ?? 1));
        const rows = Math.max(1, Math.floor(c.spec.rows ?? 1));
        const row = c.spec.row ?? 0;
        div.style.backgroundImage = `url("${resolveAssetUrl(this.packBase, c.spec.sheet!)}")`;
        div.style.backgroundPosition = `0px ${(-row * c.boxH).toFixed(2)}px`;
        void columns; void rows;
        c.sourceApplied = true;
      }
      c.ready = true;
      c.lastPos = '';
      show();
    }
  }

  destroy(): void {
    this.box?.remove();
    this.layerEls = [];
    this.clipEls = [];
    this.activeClip = undefined;
    this.lastNowMs = null;
    this.lastClickActive = false;
    this.clipOnLoad = null;
    this.suspended = false;
    this.decodeEnabled = true;
  }
}
