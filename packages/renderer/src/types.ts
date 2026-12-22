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

export type VideoMode = 'background' | 'replace';

export interface VideoSpec {
  /** HEVC with alpha（.mp4 / hvc1），由原生 AVPlayerLayer 承载（ADR-0002 / ADR-0004） */
  src: string;
  /** background（默认）：置于分层 PNG 之后作背景/光环；replace：视频替代分层 PNG 主体，失败时回退 PNG */
  mode: VideoMode;
  loop: boolean;
  fps: number;
  anchor: CharacterAnchor;
  scale: number;
  opacity: number;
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
  /** 可选台词包（包内相对路径 .json）；缺省使用内置中文台词 */
  dialogue?: string;
}

export type BubbleCategory = 'standby' | 'night' | 'idle' | 'battery' | 'click' | 'levelup';

export interface BubbleOptions {
  enabled: boolean;
  minIntervalSec: number;
  maxIntervalSec: number;
  cooldownSec: number;
  durationMs: number;
  clickCooldownSec: number;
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
  /** 宿主合并后的气泡配置（缺省字段由台词包/渲染层默认值补齐） */
  bubble?: Partial<BubbleOptions>;
  /** 独立配置的台词包覆盖（~/Library/Application Support/Aijiang/dialogue.json 或 --dialogue） */
  dialogueOverride?: unknown;
  /** 角色包内 dialogue.json 内容（由宿主读取注入，避免 WebView fetch 触碰 CSP connect-src 'none'） */
  dialoguePack?: unknown;
  /** 当前壁纸主题强调色（#RRGGBB，极光 #6EE7D3 / 樱色 #FF9FB8）；渲染层写入 --accent 联动气泡/HUD/升级卡 */
  themeAccent?: string;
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
  /** Agent 连接器聚合状态（宿主 ConnectorHost → 角色映射） */
  agentState?: string;
  agentActiveCount?: number;
  agentLabel?: string;
  agentSummary?: string;
  agentSeq?: number;
  /** 最高优先级会话的工具名（如 Bash），HUD「正在执行 Bash」优先使用 */
  agentTool?: string;
  /** 最高优先级会话的来源（claude-code / codex …），HUD 右侧次级标注 */
  agentSource?: string;
  /** 聚合器活跃会话数（多会话时 HUD 显示「· N 个任务」） */
  agentSessionCount?: number;
  /** 当前壁纸主题强调色（#RRGGBB） */
  themeAccent?: string;
  /** 当前展示的活动/状态：idle / daze / reading / tea / nap / sleep / focus / break */
  activityId?: string;
  /** 活动切换序号（宿主递增，用于去重与调试） */
  activitySeq?: number;
  /** 番茄钟阶段：off / focus / break */
  pomodoroPhase?: string;
  /** 番茄钟剩余秒数 */
  pomodoroRemainingSec?: number;
  /** 当前阶段总秒数（进度条分母） */
  pomodoroTotalSec?: number;
  /** 番茄钟轮次（从 1 开始） */
  pomodoroRound?: number;
  /** 迭代 10：AI 对话是否激活（开启 + 端点/模型合法）；仅此时偶尔说话/点击才请求宿主 LLM */
  llmEnabled?: boolean;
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
