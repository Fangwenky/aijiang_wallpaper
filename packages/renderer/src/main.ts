import './styles.css';
import { getConfig, log, onHostEvent, onState, reportBubble, reportClick, reportError, reportFps, reportReady, requestLLM } from './bridge';
import { AGENT_STATES, agentBubbleDurationMs, agentBubbleKey, agentBubbleText, agentEyeClosed, agentStateFromHost, agentVisualClass, type AgentVisualState } from './agent/status';
import { HudView } from './agent/hud';
import { loadDialogue, mergeBubbleOptions } from './bubble/dialogue';
import { BubbleScheduler, type SpeechDecision } from './bubble/scheduler';
import { LLM_RENDERER_TIMEOUT_MS, LLMRouter, isLLMTrigger, llmBubbleDurationMs, type LLMOutcome } from './bubble/llm';
import { BubbleView } from './bubble/ui';
import { BlinkController, computePose } from './character/motion';
import { loadImages, validateCharacterPack, type ImageMap } from './character/pack';
import { resolveStateVisual, resolveVisualState } from './character/expression';
import { computeLayout } from './layout';
import { createRenderer, resolveBackend } from './renderers';
import { applyThemeAccent } from './visual/theme';
import { ActivityView, activityEyeClosed, normalizeActivity, type ActivityId } from './schedule/activity';
import { PomodoroHudView } from './schedule/pomodoro';
import { LevelUpView, MOTION, spawnClickHearts, spawnGain } from './visual/feedback';
import type { BubbleCategory, BubbleOptions, CharacterPack, FrameState, HostState, LayoutInfo, Pose, RendererConfig, RendererKind } from './types';

function errMessage(e: unknown): string {
  if (e instanceof Error) return `${e.message}\n${e.stack ?? ''}`;
  return String(e);
}

window.addEventListener('error', (e) => reportError(`window.onerror: ${e.message} @${e.filename}:${e.lineno}`));
window.addEventListener('unhandledrejection', (e) => reportError(`unhandledrejection: ${errMessage(e.reason)}`));

interface Runtime {
  cfg: RendererConfig;
  pack: CharacterPack;
  images: ImageMap;
  kind: RendererKind;
  layout: LayoutInfo;
  renderer: ReturnType<typeof createRenderer>;
  host: HTMLElement;
}

const BUBBLE_CATEGORIES: BubbleCategory[] = ['standby', 'night', 'idle', 'battery', 'click', 'levelup'];

async function loadManifest(cfg: RendererConfig): Promise<unknown> {
  if (cfg.packManifest !== undefined) return cfg.packManifest;
  const url = new URL('character.json', new URL(cfg.packBase, window.location.href)).href;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`无法读取角色包清单: ${url} (${res.status})`);
  return res.json();
}

async function boot(): Promise<void> {
  const host = document.getElementById('stage-root');
  if (!host) throw new Error('缺少 #stage-root');
  const cfg = await getConfig();
  // 主题强调色：先用启动配置里的主题色，之后随宿主 state.themeAccent 联动（200ms 过渡）
  applyThemeAccent(cfg.themeAccent);
  const manifest = await loadManifest(cfg);
  const pack = validateCharacterPack(manifest);
  const images = await loadImages(pack, cfg.packBase);
  // v2 动态角色包（表情 / 弹簧物理 / 动态片段）仅由 CSS 合成后端承载；v1 角色包仍按用户配置选择后端
  const kind = pack.dynamic ? 'css' : resolveBackend(cfg.renderer);
  const layout = computeLayout(window.innerWidth, window.innerHeight, pack.canvas, pack.anchor, cfg.layout);
  const renderer = createRenderer(kind, pack, cfg, images, cfg.packBase, layout);
  await renderer.mount(host);
  const rt: Runtime = { cfg, pack, images, kind, layout, renderer, host };
  log(`renderer mounted kind=${kind} backend=${JSON.stringify(renderer.backendInfo)} pack=${pack.id} viewport=${window.innerWidth}x${window.innerHeight} dpr=${window.devicePixelRatio} layout=${JSON.stringify(layout)} video=${pack.video ? pack.video.mode : 'none'}`);

  // 气泡台词：台词包（独立覆盖 > 角色包 > 内置）+ 频率/冷却配置（宿主 config/CLI > 台词包 > 默认）
  const dialogue = await loadDialogue(pack, cfg, cfg.packBase, log);
  const bubbleOptions: BubbleOptions = mergeBubbleOptions(cfg.bubble, dialogue.options);
  let levelUpView: LevelUpView | null = null;
  const bubbleView = new BubbleView(() => (levelUpView && levelUpView.isVisible() ? levelUpView.heightPx() + 10 : 0));
  bubbleView.setLayout(layout);
  levelUpView = new LevelUpView(bubbleView.layerEl, () => bubbleView.refreshPosition());
  levelUpView.setLayout(layout);
  const hudView = new HudView();
  const activityView = new ActivityView();
  activityView.setLayout(layout);
  const pomodoroHud = new PomodoroHudView();
  const scheduler = new BubbleScheduler(dialogue, bubbleOptions);
  scheduler.start(performance.now());
  log(`bubble configured enabled=${bubbleOptions.enabled} min=${bubbleOptions.minIntervalSec} max=${bubbleOptions.maxIntervalSec} cooldown=${bubbleOptions.cooldownSec} duration=${bubbleOptions.durationMs} clickCooldown=${bubbleOptions.clickCooldownSec}`);

  let state: HostState = {
    targetFps: Math.max(0, Math.min(60, cfg.fps || 30)),
    reason: 'standby',
    paused: false,
    locked: false,
    idle: false,
    occluded: false,
    battery: false,
    disabled: false,
  };
  let targetFps = state.targetFps;
  let rafId = 0;
  let timerId = 0;
  let lastDraw = 0;
  let framesTotal = 0;
  let lastReportFrames = 0;
  let clickStart = -1;
  let clickCooldownUntil = 0;
  let lastClickPoint = { x: 0, y: 0 };
  let agentState: AgentVisualState = 'idle';
  let activityId: ActivityId = 'idle';
  let activitySeq = -1;
  // 迭代 10：AI 对话（默认关闭；仅宿主 state.llmEnabled=true 时把偶尔说话/点击交给宿主 LLM）
  let llmEnabled = false;
  const llmRouter = new LLMRouter(LLM_RENDERER_TIMEOUT_MS);
  const llmTimers = new Map<string, number>();
  rt.host.dataset.activity = 'idle';
  let lastAgentSeq = -1;
  let lastAgentBubbleAt = -1e12;
  let lastAgentBubbleKey = '';
  const blink = new BlinkController(pack.motions.blink);
  let renderErrorLogged = false;

  function bubbleContext() {
    return {
      reason: state.reason,
      targetFps: state.targetFps,
      idle: state.idle,
      battery: state.battery,
      hour: new Date().getHours(),
    };
  }

  function showBubble(
    decision: { category: string; text: string; trigger: string; lineIndex: number },
    opts?: { delayMs?: number },
  ): void {
    const options = scheduler.options;
    if (!options.enabled || !decision.text) return;
    bubbleView.show(decision.text, options, opts);
    reportBubble({ category: decision.category, trigger: decision.trigger, lineIndex: decision.lineIndex });
  }

  function handleLLMOutcome(outcome: LLMOutcome): void {
    const timer = llmTimers.get(outcome.requestId);
    if (timer !== undefined) {
      window.clearTimeout(timer);
      llmTimers.delete(outcome.requestId);
    }
    if (outcome.kind === 'reply') {
      const durationMs = llmBubbleDurationMs(bubbleOptions.durationMs, outcome.text);
      bubbleView.show(outcome.text, bubbleOptions, { variant: 'llm', durationMs });
      reportBubble({ category: 'llm', trigger: 'llm', lineIndex: -1 });
      log(`llm-reply shown chars=${outcome.text.length}`);
    } else {
      // 失败/超时/限流/关闭：自动回退到本次已选好的本地台词，气泡体验与未开启时一致
      showBubble(outcome.decision);
      log(`llm-fallback reason=${outcome.reason}`);
    }
  }

  /** 偶尔说话/点击的统一出口：LLM 开启时等宿主回复（失败/超时自动回退本地台词），否则立即显示本地台词。 */
  function speakDecision(decision: SpeechDecision, opts?: { delayMs?: number }): void {
    if (llmEnabled && isLLMTrigger(decision.trigger) && bubbleOptions.enabled && decision.text) {
      const req = llmRouter.request(decision, performance.now());
      if (req) {
        const timer = window.setTimeout(() => {
          llmTimers.delete(req.requestId);
          for (const o of llmRouter.expire(performance.now())) handleLLMOutcome(o);
        }, LLM_RENDERER_TIMEOUT_MS + 120);
        llmTimers.set(req.requestId, timer);
        requestLLM(req.payload);
        return;
      }
    }
    showBubble(decision, opts);
  }

  function applyAgentVisual(partial: Partial<HostState>): void {
    const nextState = agentStateFromHost(partial, agentState);
    const label = typeof partial.agentLabel === 'string' ? partial.agentLabel.slice(0, 32) : '';
    const count = Math.max(0, Math.min(99, Math.round(Number(partial.agentActiveCount) || 0)));
    const summary = typeof partial.agentSummary === 'string' ? partial.agentSummary.slice(0, 80) : '';
    const tool = typeof partial.agentTool === 'string' ? partial.agentTool.slice(0, 24) : '';
    const source = typeof partial.agentSource === 'string' ? partial.agentSource.slice(0, 32) : '';
    const sessions = Math.max(0, Math.min(99, Math.round(Number(partial.agentSessionCount) || 0)));
    const seq = typeof partial.agentSeq === 'number' ? partial.agentSeq : lastAgentSeq;
    const prevState = agentState;
    agentState = nextState;
    for (const s of AGENT_STATES) {
      const cls = agentVisualClass(s);
      if (cls) rt.host.classList.remove(cls);
    }
    const cls = agentVisualClass(nextState);
    if (cls) rt.host.classList.add(cls);
    const hasAgentFields = partial.agentState !== undefined || partial.agentSeq !== undefined || partial.agentLabel !== undefined || partial.agentActiveCount !== undefined;
    if (hasAgentFields) {
      // 先更新 HUD（0ms），Agent 小额气泡延迟 120ms 出现，避免同一瞬间两处同时跳动
      hudView.update({ state: nextState, label, tool, count, sessionCount: sessions, source });
    }
    if (seq !== lastAgentSeq) {
      lastAgentSeq = seq;
      const input = { state: nextState, label, count, summary };
      const text = agentBubbleText(input);
      const key = agentBubbleKey(input);
      if (text && bubbleOptions.enabled) {
        const now = performance.now();
        const urgent = nextState === 'waiting_approval' || nextState === 'error' || nextState === 'done';
        const changed = nextState !== prevState || key !== lastAgentBubbleKey;
        if (changed && (urgent || now - lastAgentBubbleAt >= 1500)) {
          bubbleView.show(text, bubbleOptions, {
            variant: 'agent',
            durationMs: agentBubbleDurationMs(bubbleOptions.durationMs),
            state: nextState,
            delayMs: MOTION.agentBubbleDelayMs,
          });
          reportBubble({ category: `agent_${nextState}`, trigger: 'agent', lineIndex: -1 });
          lastAgentBubbleAt = now;
          lastAgentBubbleKey = key;
        }
      }
    }
  }

  function applyActivityVisual(partial: Partial<HostState>): void {
    const hasFields = partial.activityId !== undefined || partial.activitySeq !== undefined;
    if (!hasFields) return;
    const next = partial.activityId !== undefined ? normalizeActivity(partial.activityId) : activityId;
    const seq = typeof partial.activitySeq === 'number' ? partial.activitySeq : activitySeq;
    if (next === activityId && seq === activitySeq) return;
    const prev = activityId;
    activityId = next;
    activitySeq = seq;
    rt.host.dataset.activity = next;
    activityView.update(next, rt.layout);
    if (next !== prev) log(`activity visual id=${next} prev=${prev}`);
  }

  function triggerClick(x?: number, y?: number): void {
    const now = performance.now();
    if (now < clickCooldownUntil) return;
    clickCooldownUntil = now + pack.motions.click.cooldownMs;
    clickStart = now;
    const px = x ?? rt.layout.left + rt.layout.width / 2;
    const py = y ?? rt.layout.top + rt.layout.height * 0.42;
    lastClickPoint = { x: px, y: py };
    spawnClickHearts(px, py, { durationMs: MOTION.heartMs });
    reportClick({ x: Math.round(px), y: Math.round(py) });
    const decision = scheduler.onClick(now, bubbleContext());
    if (decision) speakDecision(decision);
  }

  function renderFrame(now: number): void {
    let blinkClosed = false;
    if (targetFps > 2) blinkClosed = blink.tick(now);
    if (!pack.dynamic) {
      // v1：沿用既有 Agent/活动闭眼（思考/打盹）；v2 由状态表情与片段自行表达
      if (agentEyeClosed(agentState)) blinkClosed = true;
      if (activityEyeClosed(activityId)) blinkClosed = true;
    }
    const pose: Pose = computePose(now, clickStart, pack.motions.click, pack.motions);
    let expression: string | undefined;
    let clip: string | undefined;
    if (pack.dynamic) {
      const clickVisual = clickStart >= 0 && now - clickStart < Math.max(900, pack.motions.click.durationMs);
      const visualState = resolveVisualState({
        clickActive: clickVisual,
        agentState,
        activityId,
        pomodoroPhase: state.pomodoroPhase,
      });
      const resolved = resolveStateVisual(pack, visualState, blinkClosed);
      expression = resolved.expression;
      clip = resolved.clip;
    }
    const frame: FrameState = {
      pose,
      blinkClosed,
      nowMs: now,
      ...(expression !== undefined ? { expression } : {}),
      ...(clip !== undefined ? { clip } : {}),
    };
    try {
      rt.renderer.render(frame);
    } catch (e) {
      if (!renderErrorLogged) {
        renderErrorLogged = true;
        reportError(`render failed: ${errMessage(e)}`);
      }
    }
    framesTotal += 1;
    // 偶尔说话只在有帧循环（跑服务）时检查；空闲/锁屏/遮挡/暂停 0fps 不主动开口
    const decision = scheduler.maybeOccasional(now, bubbleContext());
    if (decision) speakDecision(decision);
  }

  function rafLoop(now: number): void {
    rafId = 0;
    if (targetFps <= 0) return;
    if (targetFps <= 2) {
      startLoop();
      return;
    }
    const interval = 1000 / targetFps;
    // 4ms 容差：WKWebView 的 rAF 约 30Hz 且抖动，留容差才能稳定落在目标帧率
    if (now - lastDraw >= interval - 4) {
      lastDraw = now;
      renderFrame(now);
    }
    rafId = requestAnimationFrame(rafLoop);
  }

  function lowLoop(): void {
    timerId = 0;
    if (targetFps <= 0) return;
    if (targetFps > 2) {
      startLoop();
      return;
    }
    renderFrame(performance.now());
    timerId = window.setTimeout(lowLoop, 1000 / targetFps);
  }

  function stopLoop(): void {
    if (rafId) {
      cancelAnimationFrame(rafId);
      rafId = 0;
    }
    if (timerId) {
      clearTimeout(timerId);
      timerId = 0;
    }
  }

  function startLoop(): void {
    stopLoop();
    if (targetFps <= 0) return;
    if (targetFps <= 2) {
      renderFrame(performance.now());
      timerId = window.setTimeout(lowLoop, 1000 / targetFps);
    } else {
      lastDraw = 0;
      rafId = requestAnimationFrame(rafLoop);
    }
  }

  function applyState(partial: Partial<HostState>): void {
    const prev = state;
    const nextTarget = Math.max(0, Math.min(60, Math.round(partial.targetFps ?? targetFps)));
    const prevTarget = targetFps;
    state = { ...state, ...partial, targetFps: nextTarget };
    if (typeof partial.themeAccent === 'string') applyThemeAccent(partial.themeAccent);
    if (typeof partial.llmEnabled === 'boolean' && partial.llmEnabled !== llmEnabled) {
      llmEnabled = partial.llmEnabled;
      if (!llmEnabled) {
        // 关闭 AI 对话：在途请求立刻回退本地台词，清掉超时定时器（不再等待宿主）
        for (const o of llmRouter.flush('disabled')) handleLLMOutcome(o);
        for (const [id, timer] of llmTimers) {
          window.clearTimeout(timer);
          llmTimers.delete(id);
        }
        log('llm-disabled flush');
      } else {
        log('llm-enabled');
      }
    }
    targetFps = nextTarget;
    if (targetFps !== prevTarget) {
      if (targetFps <= 0) stopLoop();
      else startLoop();
      if (targetFps > 2) blink.reset(performance.now());
    }
    const decision = scheduler.onStateChange(performance.now(), prev, state, bubbleContext());
    if (decision) showBubble(decision);
    applyAgentVisual(partial);
    applyActivityVisual(partial);
    if (partial.pomodoroPhase !== undefined) pomodoroHud.update(partial);
  }

  onState((partial) => applyState(partial));
  onHostEvent((evt) => {
    if (evt.type === 'simulate-click') triggerClick();
    else if (evt.type === 'level-up') {
      const level = Math.max(1, Math.round(Number(evt.level) || 1));
      levelUpView?.show({
        level,
        xpInLevel: Number(evt.xpInLevel),
        xpNeeded: Number(evt.xpNeeded),
      });
      // 升级卡占位期间台词气泡延迟 1.2s 再出（设计 §6.3）
      window.setTimeout(() => {
        const decision = scheduler.onLevelUp(performance.now(), level);
        if (decision) showBubble(decision, { delayMs: MOTION.agentBubbleDelayMs });
      }, MOTION.levelUpBubbleDelayMs);
    } else if (evt.type === 'affection-gain') {
      const gx = typeof evt.x === 'number' ? evt.x : lastClickPoint.x;
      const gy = typeof evt.y === 'number' ? evt.y : lastClickPoint.y;
      spawnGain(gx, gy, evt.gained);
    } else if (evt.type === 'simulate-bubble') {
      // 测试钩子：不依赖真实时间/随机间隔，直接展示指定分类的一句台词（仅显式 host 事件触发）
      const raw = String(evt.category || 'standby');
      const cat = BUBBLE_CATEGORIES.includes(raw as BubbleCategory) ? (raw as BubbleCategory) : 'standby';
      const lines = dialogue.lines[cat];
      const text = lines && lines.length > 0 ? lines[0]! : '';
      if (text) {
        bubbleView.show(text, bubbleOptions);
        reportBubble({ category: cat, trigger: 'simulate', lineIndex: 0 });
        log(`simulate-bubble category=${cat}`);
      }
    } else if (evt.type === 'llm-reply') {
      // 宿主用用户配置的端点生成好台词后送回；只接受本次在途 requestId 的回复（未知/重复一律忽略）
      const requestId = typeof evt.requestId === 'string' ? evt.requestId : '';
      const outcome = llmRouter.handleReply(requestId, evt.text);
      if (outcome) handleLLMOutcome(outcome);
    } else if (evt.type === 'llm-fallback') {
      const requestId = typeof evt.requestId === 'string' ? evt.requestId : '';
      const outcome = llmRouter.handleFallback(requestId, evt.reason);
      if (outcome) handleLLMOutcome(outcome);
    } else if (evt.type === 'schedule-say') {
      // 日程台词：活动切换 / 番茄钟阶段 / 定时提醒（气泡文案由宿主给出，渲染层不改写）
      const rawVariant = String(evt.variant || 'activity');
      const variant = rawVariant === 'pomodoro' || rawVariant === 'reminder' ? rawVariant : 'activity';
      const text = typeof evt.text === 'string' ? evt.text.trim() : '';
      if (!text) return;
      const rawDur = Math.round(Number(evt.durationMs));
      const durationMs = Math.max(1200, Math.min(12000, Number.isFinite(rawDur) && rawDur > 0 ? rawDur : 4200));
      if (bubbleOptions.enabled) {
        bubbleView.show(text, bubbleOptions, { variant, durationMs });
        reportBubble({ category: `schedule_${variant}`, trigger: 'schedule', lineIndex: -1 });
      }
      log(`schedule-say variant=${variant} len=${text.length}`);
    } else if (evt.type === 'video-status') {
      const active = evt.active === true;
      const mode = String(evt.mode || (pack.video?.mode ?? 'background'));
      const replaceActive = mode === 'replace' && active && Boolean(pack.video);
      host.classList.toggle('video-replace', replaceActive);
      log(`video-status active=${active} mode=${mode} replaceActive=${replaceActive}`);
    }
  });
  document.addEventListener('pointerdown', (e) => triggerClick(e.clientX, e.clientY));

  window.setInterval(() => {
    const frames = framesTotal - lastReportFrames;
    lastReportFrames = framesTotal;
    reportFps({ fps: frames, frames: framesTotal, targetFps, reason: state.reason, hidden: document.hidden });
  }, 1000);

  document.addEventListener('visibilitychange', () => {
    log(`visibilitychange hidden=${document.hidden}`);
  });

  let resizeTimer = 0;
  window.addEventListener('resize', () => {
    window.clearTimeout(resizeTimer);
    resizeTimer = window.setTimeout(async () => {
      try {
        await rt.renderer.destroy();
        host.replaceChildren();
        const layout = computeLayout(window.innerWidth, window.innerHeight, pack.canvas, pack.anchor, cfg.layout);
        const renderer = createRenderer(rt.kind, pack, cfg, images, cfg.packBase, layout);
        await renderer.mount(host);
        rt.layout = layout;
        rt.renderer = renderer;
        bubbleView.setLayout(layout);
        levelUpView?.setLayout(layout);
        activityView.setLayout(layout);
        reportReady({ renderer: rt.kind, packId: pack.id, viewport: [window.innerWidth, window.innerHeight], rect: layout, dpr: window.devicePixelRatio });
        // 0fps（空闲/锁屏/遮挡/暂停）重建后也要画出首帧，避免静态画面空白
        renderFrame(performance.now());
      } catch (e) {
        reportError(`resize rebuild failed: ${errMessage(e)}`);
      }
    }, 150);
  });

  reportReady({ renderer: kind, packId: pack.id, viewport: [window.innerWidth, window.innerHeight], rect: layout, dpr: window.devicePixelRatio });
  // 启动时即使宿主状态为 0fps（空闲/锁屏/遮挡），也先画一帧静态画面
  renderFrame(performance.now());
  startLoop();
}

boot().catch((e) => {
  const msg = errMessage(e);
  reportError(`boot failed: ${msg}`);
  console.error('boot failed', msg);
});
