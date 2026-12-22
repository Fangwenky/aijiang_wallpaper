import './styles.css';
import { getConfig, log, onHostEvent, onState, reportBubble, reportClick, reportError, reportFps, reportReady } from './bridge';
import { AGENT_STATES, agentBubbleDurationMs, agentBubbleKey, agentBubbleText, agentEyeClosed, agentStateFromHost, agentVisualClass, type AgentVisualState } from './agent/status';
import { loadDialogue, mergeBubbleOptions } from './bubble/dialogue';
import { BubbleScheduler } from './bubble/scheduler';
import { BubbleView } from './bubble/ui';
import { BlinkController, computePose } from './character/motion';
import { loadImages, validateCharacterPack, type ImageMap } from './character/pack';
import { computeLayout } from './layout';
import { createRenderer, resolveBackend } from './renderers';
import type { BubbleOptions, CharacterPack, FrameState, HostState, LayoutInfo, Pose, RendererConfig, RendererKind } from './types';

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

async function loadManifest(cfg: RendererConfig): Promise<unknown> {
  if (cfg.packManifest !== undefined) return cfg.packManifest;
  const url = new URL('character.json', new URL(cfg.packBase, window.location.href)).href;
  const res = await fetch(url);
  if (!res.ok) throw new Error(`无法读取角色包清单: ${url} (${res.status})`);
  return res.json();
}

function spawnHeart(x: number, y: number, durationMs: number): void {
  const el = document.createElement('div');
  el.className = 'click-heart';
  el.style.left = `${x - 12}px`;
  el.style.top = `${y - 24}px`;
  document.body.appendChild(el);
  if (typeof el.animate === 'function') {
    const anim = el.animate(
      [
        { transform: 'translateY(0) scale(0.5)', opacity: 0 },
        { transform: 'translateY(-26px) scale(1.1)', opacity: 1, offset: 0.25 },
        { transform: 'translateY(-86px) scale(0.9)', opacity: 0 },
      ],
      { duration: durationMs, easing: 'cubic-bezier(0.2, 0.7, 0.3, 1)' },
    );
    anim.onfinish = () => el.remove();
  } else {
    window.setTimeout(() => el.remove(), 200);
  }
}

async function boot(): Promise<void> {
  const host = document.getElementById('stage-root');
  if (!host) throw new Error('缺少 #stage-root');
  const cfg = await getConfig();
  const manifest = await loadManifest(cfg);
  const pack = validateCharacterPack(manifest);
  const images = await loadImages(pack, cfg.packBase);
  const kind = resolveBackend(cfg.renderer);
  const layout = computeLayout(window.innerWidth, window.innerHeight, pack.canvas, pack.anchor, cfg.layout);
  const renderer = createRenderer(kind, pack, cfg, images, cfg.packBase, layout);
  await renderer.mount(host);
  const rt: Runtime = { cfg, pack, images, kind, layout, renderer, host };
  log(`renderer mounted kind=${kind} backend=${JSON.stringify(renderer.backendInfo)} pack=${pack.id} viewport=${window.innerWidth}x${window.innerHeight} dpr=${window.devicePixelRatio} layout=${JSON.stringify(layout)} video=${pack.video ? pack.video.mode : 'none'}`);

  // 气泡台词：台词包（独立覆盖 > 角色包 > 内置）+ 频率/冷却配置（宿主 config/CLI > 台词包 > 默认）
  const dialogue = await loadDialogue(pack, cfg, cfg.packBase, log);
  const bubbleOptions: BubbleOptions = mergeBubbleOptions(cfg.bubble, dialogue.options);
  const bubbleView = new BubbleView();
  bubbleView.setLayout(layout);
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
  let agentState: AgentVisualState = 'idle';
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

  function showBubble(decision: { category: string; text: string; trigger: string; lineIndex: number }): void {
    const opts = scheduler.options;
    if (!opts.enabled || !decision.text) return;
    bubbleView.show(decision.text, opts);
    reportBubble({ category: decision.category, trigger: decision.trigger, lineIndex: decision.lineIndex });
  }

  function applyAgentVisual(partial: Partial<HostState>): void {
    const nextState = agentStateFromHost(partial, agentState);
    const label = typeof partial.agentLabel === 'string' ? partial.agentLabel.slice(0, 32) : '';
    const count = Math.max(0, Math.min(99, Math.round(Number(partial.agentActiveCount) || 0)));
    const summary = typeof partial.agentSummary === 'string' ? partial.agentSummary.slice(0, 80) : '';
    const seq = typeof partial.agentSeq === 'number' ? partial.agentSeq : lastAgentSeq;
    const prevState = agentState;
    agentState = nextState;
    for (const s of AGENT_STATES) {
      const cls = agentVisualClass(s);
      if (cls) rt.host.classList.remove(cls);
    }
    const cls = agentVisualClass(nextState);
    if (cls) rt.host.classList.add(cls);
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
          bubbleView.show(text, bubbleOptions, { variant: 'agent', durationMs: agentBubbleDurationMs(bubbleOptions.durationMs) });
          reportBubble({ category: `agent_${nextState}`, trigger: 'agent', lineIndex: -1 });
          lastAgentBubbleAt = now;
          lastAgentBubbleKey = key;
        }
      }
    }
  }

  function triggerClick(x?: number, y?: number): void {
    const now = performance.now();
    if (now < clickCooldownUntil) return;
    clickCooldownUntil = now + pack.motions.click.cooldownMs;
    clickStart = now;
    const px = x ?? rt.layout.left + rt.layout.width / 2;
    const py = y ?? rt.layout.top + rt.layout.height * 0.42;
    spawnHeart(px, py, pack.motions.click.heartMs ?? 760);
    reportClick({ x: Math.round(px), y: Math.round(py) });
    const decision = scheduler.onClick(now, bubbleContext());
    if (decision) showBubble(decision);
  }

  function renderFrame(now: number): void {
    let blinkClosed = false;
    if (targetFps > 2) blinkClosed = blink.tick(now);
    if (agentEyeClosed(agentState)) blinkClosed = true;
    const pose: Pose = computePose(now, clickStart, pack.motions.click, pack.motions);
    const frame: FrameState = { pose, blinkClosed, nowMs: now };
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
    if (decision) showBubble(decision);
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
    targetFps = nextTarget;
    if (targetFps !== prevTarget) {
      if (targetFps <= 0) stopLoop();
      else startLoop();
      if (targetFps > 2) blink.reset(performance.now());
    }
    const decision = scheduler.onStateChange(performance.now(), prev, state, bubbleContext());
    if (decision) showBubble(decision);
    applyAgentVisual(partial);
  }

  onState((partial) => applyState(partial));
  onHostEvent((evt) => {
    if (evt.type === 'simulate-click') triggerClick();
    else if (evt.type === 'level-up') {
      const level = Math.max(1, Math.round(Number(evt.level) || 1));
      const decision = scheduler.onLevelUp(performance.now(), level);
      if (decision) showBubble(decision);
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
