import type {
  CharacterLayer,
  CharacterPack,
  ClipBox,
  ClipSpec,
  DynamicSpec,
  ExpressionLayerOverride,
  ExpressionSpec,
  LayerMotion,
  LayerSpring,
  MotionSpec,
  StateVisual,
  SpringDrive,
  VideoMode,
  VisualStateName,
} from '../types';

export type ImageMap = Map<string, HTMLImageElement>;

const ID_RE = /^[a-z0-9][a-z0-9-]{1,63}$/;
const NAME_RE = /^[a-z0-9][a-z0-9_-]{0,31}$/;
const VARIANT_KEY_RE = /^[a-z0-9_-]{1,24}$/;

export const VISUAL_STATE_NAMES: VisualStateName[] = [
  'idle',
  'thinking',
  'working',
  'waiting',
  'done',
  'error',
  'click',
  'reading',
  'tea',
  'nap',
  'sleep',
  'daze',
  'focus',
  'break',
];

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function num(v: unknown, path: string, min: number, max: number): number {
  if (typeof v !== 'number' || !Number.isFinite(v) || v < min || v > max) {
    throw new Error(`character.json: ${path} 必须是 ${min}..${max} 的数字`);
  }
  return v;
}

function str(v: unknown, path: string, maxLen = 200): string {
  if (typeof v !== 'string' || v.length === 0 || v.length > maxLen) {
    throw new Error(`character.json: ${path} 必须是非空字符串（≤${maxLen}）`);
  }
  return v;
}

/** 角色包内资源路径必须是相对路径，禁止远程 URL、绝对路径与目录穿越（安全约束 S1）。 */
function safeRelativePath(v: unknown, path: string, extRe: RegExp, extLabel: string): string {
  const s = str(v, path, 160);
  if (s.startsWith('/') || s.includes('://') || s.startsWith('data:') || s.split(/[\\/]/).some((seg) => seg === '..')) {
    throw new Error(`character.json: ${path} 必须是角色包内的相对路径`);
  }
  if (!extRe.test(s)) {
    throw new Error(`character.json: ${path} 仅支持 ${extLabel} 素材`);
  }
  return s;
}

const IMAGE_EXT_RE = /\.(png|webp)$/i;
const VIDEO_EXT_RE = /\.(mp4|mov)$/i;
const DIALOGUE_EXT_RE = /\.json$/i;

function checkMotion(raw: unknown, path: string): LayerMotion | undefined {
  if (raw === undefined) return undefined;
  if (!isRecord(raw)) throw new Error(`character.json: ${path} 必须是对象`);
  const out: LayerMotion = {};
  if (raw.breathe !== undefined) out.breathe = num(raw.breathe, `${path}.breathe`, 0, 2);
  if (raw.sway !== undefined) out.sway = num(raw.sway, `${path}.sway`, 0, 2);
  if (raw.blink !== undefined) {
    if (typeof raw.blink !== 'boolean') throw new Error(`character.json: ${path}.blink 必须是布尔值`);
    out.blink = raw.blink;
  }
  return out;
}

function checkSpring(raw: unknown, path: string): LayerSpring | undefined {
  if (raw === undefined) return undefined;
  if (!isRecord(raw)) throw new Error(`character.json: ${path} 必须是对象`);
  const driveRaw = raw.drive === undefined ? 'sway' : raw.drive;
  if (driveRaw !== 'sway' && driveRaw !== 'breath') {
    throw new Error(`character.json: ${path}.drive 只能是 sway 或 breath`);
  }
  return {
    stiffness: num(raw.stiffness, `${path}.stiffness`, 0.1, 80),
    damping: num(raw.damping, `${path}.damping`, 0, 40),
    gainDeg: num(raw.gainDeg, `${path}.gainDeg`, 0, 15),
    drive: driveRaw as SpringDrive,
    kick: raw.kick === undefined ? 30 : num(raw.kick, `${path}.kick`, 0, 180),
  };
}

function checkLayer(raw: unknown, index: number): CharacterLayer {
  const path = `layers[${index}]`;
  if (!isRecord(raw)) throw new Error(`character.json: ${path} 必须是对象`);
  const id = str(raw.id, `${path}.id`, 64);
  const z = num(raw.z, `${path}.z`, -1000, 1000);
  const layer: CharacterLayer = { id, z };
  if (raw.src !== undefined && raw.variants !== undefined) {
    throw new Error(`character.json: ${path} 不能同时提供 src 与 variants`);
  }
  if (raw.src !== undefined) {
    layer.src = safeRelativePath(raw.src, `${path}.src`, IMAGE_EXT_RE, 'png/webp 分层');
  } else if (raw.variants !== undefined) {
    if (!isRecord(raw.variants) || Object.keys(raw.variants).length === 0 || Object.keys(raw.variants).length > 8) {
      throw new Error(`character.json: ${path}.variants 必须是非空对象（≤8 个变体）`);
    }
    const variants: Record<string, string> = {};
    for (const [k, v] of Object.entries(raw.variants)) {
      if (!VARIANT_KEY_RE.test(k)) throw new Error(`character.json: ${path}.variants 的键名不合法`);
      variants[k] = safeRelativePath(v, `${path}.variants.${k}`, IMAGE_EXT_RE, 'png/webp 分层');
    }
    layer.variants = variants;
    if (raw.defaultVariant !== undefined) {
      const dv = str(raw.defaultVariant, `${path}.defaultVariant`, 24);
      if (!(dv in variants)) throw new Error(`character.json: ${path}.defaultVariant 必须存在于 variants`);
      layer.defaultVariant = dv;
    } else {
      layer.defaultVariant = Object.keys(variants)[0]!;
    }
  } else {
    throw new Error(`character.json: ${path} 需要 src 或 variants`);
  }
  layer.motion = checkMotion(raw.motion, `${path}.motion`);
  if (raw.offset !== undefined) {
    if (!isRecord(raw.offset)) throw new Error(`character.json: ${path}.offset 必须是对象`);
    layer.offset = {
      x: num(raw.offset.x ?? 0, `${path}.offset.x`, -2000, 2000),
      y: num(raw.offset.y ?? 0, `${path}.offset.y`, -2000, 2000),
    };
  }
  if (raw.opacity !== undefined) layer.opacity = num(raw.opacity, `${path}.opacity`, 0, 1);
  if (raw.pivot !== undefined) {
    if (!isRecord(raw.pivot)) throw new Error(`character.json: ${path}.pivot 必须是对象`);
    layer.pivot = {
      x: num(raw.pivot.x, `${path}.pivot.x`, 0, 1),
      y: num(raw.pivot.y, `${path}.pivot.y`, 0, 1),
    };
  }
  layer.spring = checkSpring(raw.spring, `${path}.spring`);
  return layer;
}

function checkMotions(raw: unknown): MotionSpec {
  if (!isRecord(raw)) throw new Error('character.json: motions 必须是对象');
  const br = isRecord(raw.breathing) ? raw.breathing : {};
  const sw = isRecord(raw.sway) ? raw.sway : {};
  const bl = isRecord(raw.blink) ? raw.blink : {};
  const ck = isRecord(raw.click) ? raw.click : {};
  return {
    breathing: {
      cycleMs: num(br.cycleMs, 'motions.breathing.cycleMs', 400, 20000),
      translateYPx: num(br.translateYPx, 'motions.breathing.translateYPx', 0, 40),
      scaleY: num(br.scaleY, 'motions.breathing.scaleY', 0, 0.1),
    },
    sway: {
      cycleMs: num(sw.cycleMs, 'motions.sway.cycleMs', 400, 20000),
      translateXPx: num(sw.translateXPx, 'motions.sway.translateXPx', 0, 40),
      rotateDeg: num(sw.rotateDeg, 'motions.sway.rotateDeg', 0, 6),
    },
    blink: {
      minIntervalMs: num(bl.minIntervalMs, 'motions.blink.minIntervalMs', 500, 30000),
      maxIntervalMs: num(bl.maxIntervalMs, 'motions.blink.maxIntervalMs', 500, 30000),
      durationMs: num(bl.durationMs, 'motions.blink.durationMs', 40, 800),
      doubleChance: num(bl.doubleChance, 'motions.blink.doubleChance', 0, 1),
    },
    click: {
      durationMs: num(ck.durationMs, 'motions.click.durationMs', 120, 3000),
      hopPx: num(ck.hopPx, 'motions.click.hopPx', 0, 80),
      squash: num(ck.squash, 'motions.click.squash', 0, 0.3),
      cooldownMs: num(ck.cooldownMs, 'motions.click.cooldownMs', 50, 5000),
      heartMs: ck.heartMs === undefined ? 760 : num(ck.heartMs, 'motions.click.heartMs', 200, 3000),
    },
  };
}

function checkVideo(raw: unknown): CharacterPack['video'] {
  if (!isRecord(raw)) throw new Error('character.json: video 必须是对象');
  const src = safeRelativePath(raw.src, 'video.src', VIDEO_EXT_RE, 'HEVC with alpha 的 mp4/mov');
  const modeRaw = raw.mode === undefined ? 'background' : raw.mode;
  if (modeRaw !== 'background' && modeRaw !== 'replace') {
    throw new Error('character.json: video.mode 只能是 background 或 replace');
  }
  const anchorRaw = raw.anchor;
  let anchor = { x: 0.5, y: 0.5 };
  if (anchorRaw !== undefined) {
    if (!isRecord(anchorRaw)) throw new Error('character.json: video.anchor 必须是对象');
    anchor = {
      x: num(anchorRaw.x ?? 0.5, 'video.anchor.x', 0, 1),
      y: num(anchorRaw.y ?? 0.5, 'video.anchor.y', 0, 1),
    };
  }
  return {
    src,
    mode: modeRaw as VideoMode,
    loop: raw.loop !== false,
    fps: raw.fps === undefined ? 30 : num(raw.fps, 'video.fps', 1, 60),
    anchor,
    scale: raw.scale === undefined ? 1 : num(raw.scale, 'video.scale', 0.1, 4),
    opacity: raw.opacity === undefined ? 1 : num(raw.opacity, 'video.opacity', 0, 1),
  };
}

function checkBox(raw: unknown, path: string): ClipBox {
  if (raw === undefined) return { x: 0, y: 0, w: 1, h: 1 };
  if (!isRecord(raw)) throw new Error(`character.json: ${path} 必须是对象`);
  const box = {
    x: num(raw.x ?? 0, `${path}.x`, 0, 1),
    y: num(raw.y ?? 0, `${path}.y`, 0, 1),
    w: num(raw.w ?? 1, `${path}.w`, 0.01, 1),
    h: num(raw.h ?? 1, `${path}.h`, 0.01, 1),
  };
  if (box.x + box.w > 1.001 || box.y + box.h > 1.001) throw new Error(`character.json: ${path} 超出画布范围`);
  return box;
}

function checkClip(raw: unknown, name: string): ClipSpec {
  const path = `dynamic.clips.${name}`;
  if (!isRecord(raw)) throw new Error(`character.json: ${path} 必须是对象`);
  const type = raw.type;
  if (type !== 'image' && type !== 'sheet') throw new Error(`character.json: ${path}.type 只能是 image 或 sheet`);
  const out: ClipSpec = { type, box: checkBox(raw.box, `${path}.box`) };
  if (raw.opacity !== undefined) out.opacity = num(raw.opacity, `${path}.opacity`, 0, 1);
  if (type === 'image') {
    out.src = safeRelativePath(raw.src, `${path}.src`, IMAGE_EXT_RE, 'png/webp 动态片段');
    if (raw.sheet !== undefined) throw new Error(`character.json: ${path} 为 image 类型时不能提供 sheet`);
  } else {
    out.sheet = safeRelativePath(raw.sheet, `${path}.sheet`, IMAGE_EXT_RE, 'png/webp 精灵表');
    out.frameWidth = num(raw.frameWidth, `${path}.frameWidth`, 8, 2048);
    out.frameHeight = num(raw.frameHeight, `${path}.frameHeight`, 8, 2048);
    out.columns = num(raw.columns, `${path}.columns`, 1, 32);
    out.rows = num(raw.rows, `${path}.rows`, 1, 32);
    out.row = raw.row === undefined ? 0 : num(raw.row, `${path}.row`, 0, (out.rows ?? 1) - 1);
    out.frames = raw.frames === undefined ? (out.columns ?? 1) : num(raw.frames, `${path}.frames`, 1, out.columns ?? 1);
    out.fps = raw.fps === undefined ? 6 : num(raw.fps, `${path}.fps`, 1, 30);
    out.loop = raw.loop !== false;
    if (raw.src !== undefined) throw new Error(`character.json: ${path} 为 sheet 类型时不能提供 src`);
  }
  return out;
}

function checkExpressionOverride(raw: unknown, path: string, layer: CharacterLayer | undefined): ExpressionLayerOverride {
  if (!isRecord(raw)) throw new Error(`character.json: ${path} 必须是对象`);
  if (!layer) throw new Error(`character.json: ${path} 引用了不存在的图层`);
  const out: ExpressionLayerOverride = {};
  if (raw.opacity !== undefined) out.opacity = num(raw.opacity, `${path}.opacity`, 0, 1);
  if (raw.dx !== undefined) out.dx = num(raw.dx, `${path}.dx`, -400, 400);
  if (raw.dy !== undefined) out.dy = num(raw.dy, `${path}.dy`, -400, 400);
  if (raw.rot !== undefined) out.rot = num(raw.rot, `${path}.rot`, -30, 30);
  if (raw.scaleX !== undefined) out.scaleX = num(raw.scaleX, `${path}.scaleX`, 0.2, 3);
  if (raw.scaleY !== undefined) out.scaleY = num(raw.scaleY, `${path}.scaleY`, 0.2, 3);
  if (raw.variant !== undefined) {
    const v = str(raw.variant, `${path}.variant`, 24);
    if (layer.variants && !(v in layer.variants)) throw new Error(`character.json: ${path}.variant 必须是图层已有变体`);
    if (!layer.variants) throw new Error(`character.json: ${path}.variant 只能用于提供 variants 的图层`);
    out.variant = v;
  }
  return out;
}

function checkDynamic(raw: unknown, layers: CharacterLayer[]): DynamicSpec {
  if (!isRecord(raw)) throw new Error('character.json: dynamic 必须是对象');
  if (raw.version !== 1) throw new Error('character.json: dynamic.version 仅支持 1');
  const layerById = new Map(layers.map((l) => [l.id, l] as const));
  const out: DynamicSpec = { version: 1 };
  if (raw.thumb !== undefined) out.thumb = safeRelativePath(raw.thumb, 'dynamic.thumb', IMAGE_EXT_RE, 'png/webp 缩略图');
  if (raw.priority !== undefined) out.priority = Math.round(num(raw.priority, 'dynamic.priority', 0, 1000));

  const expressions: Record<string, ExpressionSpec> = {};
  if (raw.expressions !== undefined) {
    if (!isRecord(raw.expressions) || Object.keys(raw.expressions).length === 0 || Object.keys(raw.expressions).length > 32) {
      throw new Error('character.json: dynamic.expressions 必须是 1..32 个表情的对象');
    }
    for (const [name, specRaw] of Object.entries(raw.expressions)) {
      if (!NAME_RE.test(name)) throw new Error(`character.json: dynamic.expressions 的键名不合法: ${name}`);
      const path = `dynamic.expressions.${name}`;
      if (!isRecord(specRaw)) throw new Error(`character.json: ${path} 必须是对象`);
      if (!isRecord(specRaw.layers)) throw new Error(`character.json: ${path}.layers 必须是对象`);
      const spec: ExpressionSpec = { layers: {} };
      for (const [layerId, ov] of Object.entries(specRaw.layers)) {
        spec.layers[layerId] = checkExpressionOverride(ov, `${path}.layers.${layerId}`, layerById.get(layerId));
      }
      expressions[name] = spec;
    }
  }
  if (Object.keys(expressions).length > 0) out.expressions = expressions;

  const clips: Record<string, ClipSpec> = {};
  if (raw.clips !== undefined) {
    if (!isRecord(raw.clips) || Object.keys(raw.clips).length === 0 || Object.keys(raw.clips).length > 24) {
      throw new Error('character.json: dynamic.clips 必须是 1..24 个片段的非空对象');
    }
    for (const [name, specRaw] of Object.entries(raw.clips)) {
      if (!NAME_RE.test(name)) throw new Error(`character.json: dynamic.clips 的键名不合法: ${name}`);
      clips[name] = checkClip(specRaw, name);
    }
    out.clips = clips;
  }

  if (raw.blinkExpression !== undefined) {
    const name = str(raw.blinkExpression, 'dynamic.blinkExpression', 32);
    if (!(name in expressions)) throw new Error('character.json: dynamic.blinkExpression 必须存在于 dynamic.expressions');
    out.blinkExpression = name;
  }
  if (raw.defaultExpression !== undefined) {
    const name = str(raw.defaultExpression, 'dynamic.defaultExpression', 32);
    if (!(name in expressions)) throw new Error('character.json: dynamic.defaultExpression 必须存在于 dynamic.expressions');
    out.defaultExpression = name;
  }

  if (raw.states !== undefined) {
    if (!isRecord(raw.states)) throw new Error('character.json: dynamic.states 必须是对象');
    const states: Partial<Record<VisualStateName, StateVisual>> = {};
    for (const [stateRaw, specRaw] of Object.entries(raw.states)) {
      if (!(VISUAL_STATE_NAMES as string[]).includes(stateRaw)) {
        throw new Error(`character.json: dynamic.states 的状态名不合法: ${stateRaw}`);
      }
      if (!isRecord(specRaw)) throw new Error(`character.json: dynamic.states.${stateRaw} 必须是对象`);
      const sv: StateVisual = {};
      if (specRaw.expression !== undefined) {
        const name = str(specRaw.expression, `dynamic.states.${stateRaw}.expression`, 32);
        if (!(name in expressions)) throw new Error(`character.json: dynamic.states.${stateRaw}.expression 未定义`);
        sv.expression = name;
      }
      if (specRaw.clip !== undefined) {
        const name = str(specRaw.clip, `dynamic.states.${stateRaw}.clip`, 32);
        if (!(name in clips)) throw new Error(`character.json: dynamic.states.${stateRaw}.clip 未定义`);
        sv.clip = name;
      }
      if (sv.expression === undefined && sv.clip === undefined) {
        throw new Error(`character.json: dynamic.states.${stateRaw} 需要 expression 或 clip`);
      }
      states[stateRaw as VisualStateName] = sv;
    }
    out.states = states;
  }
  return out;
}

/** 校验并规范化 character.json；任何不合法字段直接抛错，避免半加载状态。 */
export function validateCharacterPack(raw: unknown): CharacterPack {
  if (!isRecord(raw)) throw new Error('character.json 必须是对象');
  if (raw.format !== 'aijiang-character') throw new Error('character.json: format 必须为 aijiang-character');
  if (raw.formatVersion !== 1 && raw.formatVersion !== 2) {
    throw new Error('character.json: 仅支持 formatVersion 1 或 2');
  }
  const formatVersion = raw.formatVersion as 1 | 2;
  const id = str(raw.id, 'id', 64);
  if (!ID_RE.test(id)) throw new Error('character.json: id 只能包含小写字母、数字和连字符');
  if (!isRecord(raw.canvas)) throw new Error('character.json: canvas 必须是对象');
  const canvas = {
    width: num(raw.canvas.width, 'canvas.width', 64, 4096),
    height: num(raw.canvas.height, 'canvas.height', 64, 4096),
  };
  if (!isRecord(raw.anchor)) throw new Error('character.json: anchor 必须是对象');
  const anchor = {
    x: num(raw.anchor.x, 'anchor.x', 0, 1),
    y: num(raw.anchor.y, 'anchor.y', 0, 1),
  };
  if (!Array.isArray(raw.layers) || raw.layers.length === 0 || raw.layers.length > 64) {
    throw new Error('character.json: layers 必须是 1..64 个图层的数组');
  }
  const layers = raw.layers.map((l, i) => checkLayer(l, i));
  const ids = new Set<string>();
  for (const l of layers) {
    if (ids.has(l.id)) throw new Error(`character.json: 图层 id 重复: ${l.id}`);
    ids.add(l.id);
  }
  layers.sort((a, b) => a.z - b.z);
  let video: CharacterPack['video'];
  if (raw.video !== undefined && raw.video !== null) {
    video = checkVideo(raw.video);
  }
  let dynamic: DynamicSpec | undefined;
  if (raw.dynamic !== undefined && raw.dynamic !== null) {
    if (formatVersion !== 2) throw new Error('character.json: dynamic 扩展需要 formatVersion 2');
    dynamic = checkDynamic(raw.dynamic, layers);
  }
  let dialogue: string | undefined;
  if (raw.dialogue !== undefined && raw.dialogue !== null) {
    dialogue = safeRelativePath(raw.dialogue, 'dialogue', DIALOGUE_EXT_RE, 'json 台词包');
  }
  const pack: CharacterPack = {
    format: 'aijiang-character',
    formatVersion,
    id,
    name: str(raw.name, 'name', 120),
    version: str(raw.version, 'version', 32),
    license: str(raw.license, 'license', 120),
    author: raw.author === undefined ? undefined : str(raw.author, 'author', 120),
    description: raw.description === undefined ? undefined : str(raw.description, 'description', 400),
    canvas,
    anchor,
    layers,
    motions: checkMotions(raw.motions),
    ...(video ? { video } : {}),
    ...(dynamic ? { dynamic } : {}),
    ...(dialogue ? { dialogue } : {}),
  };
  return pack;
}

/** 汇总角色包引用的分层图片相对路径（loadImages 用，视频/片段/台词不进 <img> 加载）。 */
export function collectImagePaths(pack: CharacterPack): string[] {
  const paths = new Set<string>();
  for (const l of pack.layers) {
    if (l.src) paths.add(l.src);
    if (l.variants) for (const v of Object.values(l.variants)) paths.add(v);
  }
  return [...paths];
}

/** 汇总 dynamic 扩展引用的片段与缩略图路径（渲染层预加载 / 宿主校验）。 */
export function collectDynamicAssetPaths(pack: CharacterPack): string[] {
  const d = pack.dynamic;
  if (!d) return [];
  const paths = new Set<string>();
  if (d.thumb) paths.add(d.thumb);
  if (d.clips) {
    for (const clip of Object.values(d.clips)) {
      if (clip.type === 'image' && clip.src) paths.add(clip.src);
      if (clip.type === 'sheet' && clip.sheet) paths.add(clip.sheet);
    }
  }
  return [...paths];
}

/** 汇总角色包引用的全部相对资源路径（含可选透明视频与动态素材）。 */
export function collectAssetPaths(pack: CharacterPack): string[] {
  const paths = collectImagePaths(pack);
  if (pack.video) paths.push(pack.video.src);
  for (const p of collectDynamicAssetPaths(pack)) paths.push(p);
  return [...new Set(paths)];
}

export function resolveAssetUrl(packBase: string, rel: string): string {
  const base = new URL(packBase, window.location.href).href;
  return new URL(rel, base).href;
}

function loadImage(url: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.decoding = 'async';
    img.onload = () => resolve(img);
    img.onerror = () => reject(new Error(`加载角色素材失败: ${url}`));
    img.src = url;
  });
}

export async function loadImages(pack: CharacterPack, packBase: string): Promise<ImageMap> {
  const entries = await Promise.all(
    collectImagePaths(pack).map(async (rel) => {
      const url = resolveAssetUrl(packBase, rel);
      const img = await loadImage(url);
      return [url, img] as const;
    }),
  );
  return new Map(entries);
}

export function imageFor(images: ImageMap, packBase: string, rel: string): HTMLImageElement {
  const url = resolveAssetUrl(packBase, rel);
  const img = images.get(url);
  if (!img) throw new Error(`角色素材未加载: ${rel}`);
  return img;
}

export function layerVariantRel(layer: CharacterLayer, variant?: string): string {
  if (layer.variants) {
    const name = variant && variant in layer.variants ? variant : (layer.defaultVariant ?? Object.keys(layer.variants)[0]!);
    const rel = layer.variants[name];
    if (!rel) throw new Error(`图层 ${layer.id} 缺少变体 ${name}`);
    return rel;
  }
  if (!layer.src) throw new Error(`图层 ${layer.id} 没有素材`);
  return layer.src;
}
