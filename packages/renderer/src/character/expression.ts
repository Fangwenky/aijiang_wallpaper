import type {
  CharacterLayer,
  CharacterPack,
  ExpressionLayerOverride,
  ExpressionSpec,
  VisualStateName,
} from '../types';
import type { AgentVisualState } from '../agent/status';
import type { ActivityId } from '../schedule/activity';

export interface VisualStateInput {
  /** 点击反应窗口内（点击后约 900ms） */
  clickActive?: boolean;
  agentState?: AgentVisualState;
  activityId?: ActivityId;
  pomodoroPhase?: string;
}

/**
 * 把 Agent 状态 / 待机活动 / 点击合并为角色视觉状态（纯函数，可单测）。
 * 优先级：点击反应 > Agent（思考/执行/等待/完成/出错）> 日程活动（阅读/喝茶/打盹/专注/休息）> 待机。
 */
export function resolveVisualState(input: VisualStateInput): VisualStateName {
  if (input.clickActive) return 'click';
  switch (input.agentState) {
    case 'thinking':
      return 'thinking';
    case 'running_tool':
      return 'working';
    case 'waiting_approval':
      return 'waiting';
    case 'done':
      return 'done';
    case 'error':
      return 'error';
    default:
      break;
  }
  const act = input.activityId;
  if (act && act !== 'idle') return act;
  if (input.pomodoroPhase === 'focus') return 'focus';
  if (input.pomodoroPhase === 'break') return 'break';
  return 'idle';
}

export interface ResolvedVisual {
  state: VisualStateName;
  /** dynamic.expressions 的键；未定义时后端渲染图层默认状态 */
  expression?: string;
  /** dynamic.clips 的键；激活时替代分层渲染 */
  clip?: string;
}

/**
 * 解析当前状态对应的表情与片段（纯函数）。
 * 眨眼只对「非闭眼类状态」叠加 blinkExpression；nap / sleep 由状态自身表达闭眼。
 */
export function resolveStateVisual(
  pack: CharacterPack,
  state: VisualStateName,
  blinkClosed: boolean,
): ResolvedVisual {
  const d = pack.dynamic;
  if (!d) return { state };
  const sv = d.states?.[state];
  const clip = sv?.clip;
  let expression: string | undefined = sv?.expression;
  if (expression === undefined && clip === undefined) expression = d.defaultExpression;
  const eyesClosedState = state === 'nap' || state === 'sleep';
  if (blinkClosed && !eyesClosedState && d.blinkExpression) expression = d.blinkExpression;
  return { state, expression, clip };
}

export interface LayerVisualTarget {
  opacity: number;
  dx: number;
  dy: number;
  rot: number;
  scaleX: number;
  scaleY: number;
  /** 需要显示的变体名（有 variants 的图层）；未指定时沿用默认变体 */
  variant?: string;
}

const ZERO_OVERRIDE: ExpressionLayerOverride = {};

/** 解析某图层在当前表情下的目标（缺省回退图层默认不透明度 / 变换）。 */
export function resolveLayerVisual(layer: CharacterLayer, expr: ExpressionSpec | undefined): LayerVisualTarget {
  const ov = expr?.layers[layer.id] ?? ZERO_OVERRIDE;
  return {
    opacity: ov.opacity ?? layer.opacity ?? 1,
    dx: ov.dx ?? 0,
    dy: ov.dy ?? 0,
    rot: ov.rot ?? 0,
    scaleX: ov.scaleX ?? 1,
    scaleY: ov.scaleY ?? 1,
    variant: ov.variant,
  };
}

/** 查找角色包中指定名称的表情定义。 */
export function expressionFor(pack: CharacterPack, name: string | undefined): ExpressionSpec | undefined {
  if (!name) return undefined;
  return pack.dynamic?.expressions?.[name];
}
