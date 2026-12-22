import type { BubbleCategory, BubbleOptions, CharacterPack, RendererConfig } from '../types';

export interface DialoguePack {
  format: 'aijiang-dialogue';
  version: 1;
  lines: Partial<Record<BubbleCategory, string[]>>;
  options?: Partial<BubbleOptions>;
}

export const BUBBLE_CATEGORIES: BubbleCategory[] = ['standby', 'night', 'idle', 'battery', 'click', 'levelup'];

export const DEFAULT_BUBBLE_OPTIONS: BubbleOptions = {
  enabled: true,
  minIntervalSec: 28,
  maxIntervalSec: 70,
  cooldownSec: 6,
  durationMs: 4200,
  clickCooldownSec: 1.5,
};

/** 内置中文台词：角色包未提供 dialogue.json 且无独立覆盖时使用。项目原创文案。 */
export const BUILTIN_DIALOGUE: DialoguePack = {
  format: 'aijiang-dialogue',
  version: 1,
  lines: {
    standby: ['今天也要元气满满呀～', '我就在桌面上陪着你。', '记得起来活动一下肩膀哦。', '桌面交给我，你放心忙吧。'],
    night: ['夜深了，早点休息吧。', '眼睛累了吗？看看远处放松一下。', '夜间模式开启，我会安静一点。'],
    idle: ['你离开一会儿啦？我先在这儿等你。', '空闲中……我整理一下裙摆。', '回来记得叫我一声呀。'],
    battery: ['电量不多啦，记得插上电源。', '省电模式：我也放慢一点动作。'],
    click: ['嗯？我在呢！', '要我陪你聊聊天吗？', '嘿嘿，戳我做什么呀～', '今天也谢谢你的陪伴。'],
    levelup: ['好感度升级到 Lv.{level} 啦，谢谢你！', '我们又更熟悉了一点呢（Lv.{level}）。'],
  },
};

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function clampNum(v: unknown, path: string, min: number, max: number): number | undefined {
  if (v === undefined) return undefined;
  if (typeof v !== 'number' || !Number.isFinite(v)) throw new Error(`dialogue.json: ${path} 必须是数字`);
  return Math.max(min, Math.min(max, v));
}

/** 严格校验台词包；拒绝未知字段类别、空行、超长行与非对象结构。 */
export function validateDialoguePack(raw: unknown): DialoguePack {
  if (!isRecord(raw)) throw new Error('dialogue.json 必须是对象');
  if (raw.format !== 'aijiang-dialogue') throw new Error('dialogue.json: format 必须为 aijiang-dialogue');
  if (raw.version !== 1) throw new Error('dialogue.json: 仅支持 version 1');
  if (!isRecord(raw.lines)) throw new Error('dialogue.json: lines 必须是对象');
  const lines: Partial<Record<BubbleCategory, string[]>> = {};
  for (const [k, v] of Object.entries(raw.lines)) {
    if (!BUBBLE_CATEGORIES.includes(k as BubbleCategory)) throw new Error(`dialogue.json: 未知台词分类 ${k}`);
    if (!Array.isArray(v) || v.length === 0 || v.length > 60) {
      throw new Error(`dialogue.json: lines.${k} 必须是 1..60 条台词的数组`);
    }
    const arr: string[] = [];
    for (const item of v) {
      if (typeof item !== 'string' || item.length === 0 || item.length > 160) {
        throw new Error(`dialogue.json: lines.${k} 的每条台词必须是非空字符串（≤160）`);
      }
      arr.push(item);
    }
    lines[k as BubbleCategory] = arr;
  }
  if (Object.keys(lines).length === 0) throw new Error('dialogue.json: 至少需要一个台词分类');
  let options: Partial<BubbleOptions> | undefined;
  if (raw.options !== undefined) {
    if (!isRecord(raw.options)) throw new Error('dialogue.json: options 必须是对象');
    const o: Partial<BubbleOptions> = {};
    if (raw.options.enabled !== undefined) {
      if (typeof raw.options.enabled !== 'boolean') throw new Error('dialogue.json: options.enabled 必须是布尔值');
      o.enabled = raw.options.enabled;
    }
    const minIntervalSec = clampNum(raw.options.minIntervalSec, 'options.minIntervalSec', 1, 3600);
    if (minIntervalSec !== undefined) o.minIntervalSec = minIntervalSec;
    const maxIntervalSec = clampNum(raw.options.maxIntervalSec, 'options.maxIntervalSec', 1, 7200);
    if (maxIntervalSec !== undefined) o.maxIntervalSec = maxIntervalSec;
    const cooldownSec = clampNum(raw.options.cooldownSec, 'options.cooldownSec', 0, 3600);
    if (cooldownSec !== undefined) o.cooldownSec = cooldownSec;
    const durationMs = clampNum(raw.options.durationMs, 'options.durationMs', 800, 20000);
    if (durationMs !== undefined) o.durationMs = durationMs;
    const clickCooldownSec = clampNum(raw.options.clickCooldownSec, 'options.clickCooldownSec', 0, 60);
    if (clickCooldownSec !== undefined) o.clickCooldownSec = clickCooldownSec;
    options = o;
  }
  return { format: 'aijiang-dialogue', version: 1, lines, ...(options ? { options } : {}) };
}

/** 合并优先级：内置默认 < 台词包 options < 宿主 config/CLI 覆盖。 */
export function mergeBubbleOptions(host?: Partial<BubbleOptions>, packOptions?: Partial<BubbleOptions>): BubbleOptions {
  const merged: BubbleOptions = { ...DEFAULT_BUBBLE_OPTIONS, ...(packOptions ?? {}), ...(host ?? {}) };
  const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, Number.isFinite(v) ? v : lo));
  const out: BubbleOptions = {
    enabled: merged.enabled !== false,
    minIntervalSec: clamp(merged.minIntervalSec, 1, 3600),
    maxIntervalSec: clamp(merged.maxIntervalSec, 1, 7200),
    cooldownSec: clamp(merged.cooldownSec, 0, 3600),
    durationMs: clamp(merged.durationMs, 800, 20000),
    clickCooldownSec: clamp(merged.clickCooldownSec, 0, 60),
  };
  if (out.maxIntervalSec < out.minIntervalSec) out.maxIntervalSec = out.minIntervalSec;
  return out;
}

export async function loadDialogue(
  _pack: CharacterPack,
  cfg: RendererConfig,
  _packBase: string,
  logFn?: (msg: string) => void,
): Promise<DialoguePack> {
  if (cfg.dialogueOverride !== undefined && cfg.dialogueOverride !== null) {
    try {
      const parsed = validateDialoguePack(cfg.dialogueOverride);
      logFn?.(`dialogue source=override lines=${Object.values(parsed.lines).reduce((n, a) => n + (a?.length ?? 0), 0)}`);
      return parsed;
    } catch (e) {
      logFn?.(`dialogue override invalid, fallback: ${e instanceof Error ? e.message : String(e)}`);
    }
  }
  if (cfg.dialoguePack !== undefined && cfg.dialoguePack !== null) {
    try {
      const parsed = validateDialoguePack(cfg.dialoguePack);
      logFn?.(`dialogue source=pack lines=${Object.values(parsed.lines).reduce((n, a) => n + (a?.length ?? 0), 0)}`);
      return parsed;
    } catch (e) {
      logFn?.(`dialogue pack invalid, fallback: ${e instanceof Error ? e.message : String(e)}`);
    }
  }
  logFn?.('dialogue source=builtin');
  return BUILTIN_DIALOGUE;
}
