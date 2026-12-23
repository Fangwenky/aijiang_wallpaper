// AI 酱角色包格式 v1/v2（Aijiang Character Pack）与舞台渲染层共享类型。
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

export type SpringDrive = 'sway' | 'breath';

/** 图层弹簧物理：围绕 pivot 的阻尼摆动（头发 / 裙摆 / 飘带），由待机摇摆与点击冲击驱动。 */
export interface LayerSpring {
  /** 弹簧刚度（1/s²，越大回弹越快） */
  stiffness: number;
  /** 阻尼（1/s，越大越快停下） */
  damping: number;
  /** 静止目标角度相对驱动相位的最大偏转（度） */
  gainDeg: number;
  /** 驱动源：sway（默认，跟随摇摆）或 breath（跟随呼吸） */
  drive?: SpringDrive;
  /** 点击瞬间注入的角速度（deg/s，默认 30） */
  kick?: number;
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
  /** 图层默认不透明度（0..1，默认 1；用于默认隐藏的表情部件） */
  opacity?: number;
  /** 该图层的变换原点（归一化画布坐标，缺省为角色 anchor） */
  pivot?: CharacterAnchor;
  /** 可选阻尼弹簧（v2 动态角色包） */
  spring?: LayerSpring;
}

export interface MotionSpec {
  breathing: { cycleMs: number; translateYPx: number; scaleY: number };
  sway: { cycleMs: number; translateXPx: number; rotateDeg: number };
  blink: { minIntervalMs: number; maxIntervalMs: number; durationMs: number; doubleChance: number };
  click: { durationMs: number; hopPx: number; squash: number; cooldownMs: number; heartMs?: number };
}

/** 表情对单个图层的覆盖（未声明的字段沿用图层默认值）。 */
export interface ExpressionLayerOverride {
  opacity?: number;
  /** 画布像素位移 */
  dx?: number;
  dy?: number;
  /** 旋转角度（度） */
  rot?: number;
  scaleX?: number;
  scaleY?: number;
  /** 切换到该图层变体（仅当图层提供 variants 时有效） */
  variant?: string;
}

export interface ExpressionSpec {
  /** 图层 id → 覆盖；缺省图层保持默认。空对象表示「默认表情」。 */
  layers: Record<string, ExpressionLayerOverride>;
}

export interface ClipBox {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** 动态片段：image（带动画的 WebP，循环播放）或 sheet（精灵表按行逐帧播放）。 */
export interface ClipSpec {
  type: 'image' | 'sheet';
  /** type=image：循环动画 WebP */
  src?: string;
  /** type=sheet：精灵表 PNG/WebP */
  sheet?: string;
  frameWidth?: number;
  frameHeight?: number;
  columns?: number;
  rows?: number;
  row?: number;
  frames?: number;
  fps?: number;
  loop?: boolean;
  /** 片段在逻辑画布中的归一化矩形（默认整画布） */
  box?: ClipBox;
  opacity?: number;
}

export type VisualStateName =
  | 'idle'
  | 'thinking'
  | 'working'
  | 'waiting'
  | 'done'
  | 'error'
  | 'click'
  | 'reading'
  | 'tea'
  | 'nap'
  | 'sleep'
  | 'daze'
  | 'focus'
  | 'break';

export interface StateVisual {
  /** 表情名（dynamic.expressions 的键） */
  expression?: string;
  /** 片段名（dynamic.clips 的键） */
  clip?: string;
}

/** v2 动态角色包扩展块：表情、状态联动、动态片段与展示排序。 */
export interface DynamicSpec {
  version: 1;
  /** 卡片缩略图（包内相对路径 png/webp；可选） */
  thumb?: string;
  /** 本地默认角色选择优先级（0..1000，越大越优先；可选） */
  priority?: number;
  /** 眨眼时切换到的表情名（dynamic.expressions 的键） */
  blinkExpression?: string;
  /** 默认表情名（缺省使用图层默认状态） */
  defaultExpression?: string;
  expressions?: Record<string, ExpressionSpec>;
  clips?: Record<string, ClipSpec>;
  states?: Partial<Record<VisualStateName, StateVisual>>;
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
  formatVersion: 1 | 2;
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
  /** v2：动态角色扩展（表情 / 片段 / 状态映射） */
  dynamic?: DynamicSpec;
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
  /** v2 动态角色：当前表情名（dynamic.expressions 的键） */
  expression?: string;
  /** v2 动态角色：当前动态片段名（dynamic.clips 的键）；激活时替代分层渲染 */
  clip?: string;
}
