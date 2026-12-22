// AI 酱角色包格式 v1（Aijiang Character Pack）与舞台渲染层共享类型。
export type RendererKind = 'pixi' | 'canvas' | 'css';
export type RendererSetting = 'auto' | RendererKind;

export interface CharacterCanvas {
  width: number;
  height: number;
}

export interface CharacterAnchor {
  x: number;
  y: number;
}

export interface LayerMotion {
  /** 呼吸权重（0 = 不参与，1 = 完整幅度） */
  breathe?: number;
  /** 摇摆权重 */
  sway?: number;
  /** 该层是否承载眨眼变体（variants.open / variants.closed） */
  blink?: boolean;
}

export interface CharacterLayer {
  id: string;
  z: number;
  /** 单图层的相对路径（与 variants 二选一） */
  src?: string;
  /** 多状态变体，例如 { open: 'layers/eyes-open.png', closed: 'layers/eyes-closed.png' } */
  variants?: Record<string, string>;
  defaultVariant?: string;
  motion?: LayerMotion;
  offset?: { x: number; y: number };
}

export interface MotionSpec {
  breathing: { cycleMs: number; translateYPx: number; scaleY: number };
  sway: { cycleMs: number; translateXPx: number; rotateDeg: number };
  blink: { minIntervalMs: number; maxIntervalMs: number; durationMs: number; doubleChance: number };
  click: { durationMs: number; hopPx: number; squash: number; cooldownMs: number; heartMs?: number };
}

export interface VideoSpec {
  /** HEVC with alpha（.mp4 / hvc1），由原生 AVPlayerLayer 承载；本迭代仅定义格式，播放实现见 PLAN 标注 */
  src: string;
  loop?: boolean;
  fps?: number;
  anchor?: CharacterAnchor;
  scale?: number;
  opacity?: number;
}

export interface CharacterPack {
  format: 'aijiang-character';
  formatVersion: 1;
  id: string;
  name: string;
  version: string;
  license: string;
  author?: string;
  description?: string;
  canvas: CharacterCanvas;
  anchor: CharacterAnchor;
  layers: CharacterLayer[];
  motions: MotionSpec;
  video?: VideoSpec;
}

export interface RendererConfig {
  version: string;
  renderer: RendererSetting;
  fps: number;
  idleSec: number;
  layout: string;
  packId: string;
  packBase: string;
  packManifest?: unknown;
  pixiResolution?: number;
  canvasResolution?: number;
}

export interface HostState {
  targetFps: number;
  reason: string;
  paused: boolean;
  locked: boolean;
  idle: boolean;
  occluded: boolean;
  battery: boolean;
  disabled: boolean;
}

export interface ReadyInfo {
  renderer: RendererKind;
  packId: string;
  viewport: [number, number];
  rect: LayoutRect;
  dpr: number;
}

export interface LayoutRect {
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface LayoutInfo extends LayoutRect {
  scale: number;
  canvasW: number;
  canvasH: number;
  viewportW: number;
  viewportH: number;
}

export interface Pose {
  /** -1..1 呼吸相位 */
  breath: number;
  /** -1..1 摇摆相位 */
  sway: number;
  /** 点击跳起高度（canvas 像素） */
  hop: number;
  /** 点击挤压量 0..1 */
  squash: number;
  clickActive: boolean;
  clickPhase: number;
}

export interface FrameState {
  pose: Pose;
  blinkClosed: boolean;
  /** 单调毫秒时间戳，供后端需要时使用 */
  nowMs: number;
}
