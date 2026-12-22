/*
 * AI 酱壁纸引擎 · M0 技术预研原型主进程
 * 目标：验证 macOS 27 (arm64) 上的桌面层透明窗口（P1）、置顶透明浮窗（P2）、自绘壁纸层（P3），
 * 并采集 CPU / 内存 / 帧率 / 状态切换数据。
 *
 * 安全基线（对应 PLAN 7.4.1 S1/S2）：渲染进程 contextIsolation + sandbox + 禁用 nodeIntegration，
 * 只通过 preload 暴露最小 API；不发起任何网络请求，不修改系统壁纸设置/文件。
 */
import {
  app,
  BrowserWindow,
  Display,
  globalShortcut,
  ipcMain,
  Menu,
  nativeImage,
  powerMonitor,
  screen,
  Tray
} from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as os from 'node:os';

type Mode = 'desktop' | 'floating' | 'wallpaper';

function argValue(name: string, fallback?: string): string | undefined {
  const prefix = '--' + name + '=';
  const hit = process.argv.find((a) => a.startsWith(prefix));
  return hit ? hit.slice(prefix.length) : fallback;
}

const MODE = (argValue('mode', 'desktop') as Mode);
const BASE_FPS = Number(argValue('fps', '30'));
const IDLE_SEC = Number(argValue('idle-sec', '60'));
const STATS = argValue('stats', '');
const LABEL = argValue('label', MODE);
const ACTIVATION = argValue('activation', 'accessory') as 'regular' | 'accessory' | 'prohibited';
const FLOAT_LEVEL = argValue('float-level', 'floating');
const ALWAYS_ON_TOP = argValue('always-on-top', '1') === '1';
const VISIBLE_ON_FULLSCREEN = argValue('visible-on-fullscreen', '1') === '1';
const START_DISABLED = argValue('start-disabled', '0') === '1';
const NO_TRAY = argValue('no-tray', '0') === '1';
const SIMULATE_BATTERY = argValue('simulate-battery', '0') === '1';
const IGNORE_HIT = argValue('ignore-hit', '0') === '1';
const LAYOUT = argValue('layout', 'default') || 'default';
const HITTEST = MODE !== 'wallpaper' && !IGNORE_HIT;

const STAGE_HTML = path.join(__dirname, '..', 'src', 'stage', 'stage.html');
const PRELOAD = path.join(__dirname, 'preload.js');

interface RuntimeState {
  disabled: boolean;
  locked: boolean;
  suspended: boolean;
  idle: boolean;
  battery: boolean;
  simulatedBattery: boolean;
}

const runtime: RuntimeState = {
  disabled: START_DISABLED,
  locked: false,
  suspended: false,
  idle: false,
  battery: false,
  simulatedBattery: SIMULATE_BATTERY
};

const windows = new Map<number, BrowserWindow>(); // display.id -> window
const ignoreMouseByWin = new Map<number, boolean>(); // webContents.id -> ignoring mouse?
const rendererInfo = new Map<number, { fps: number; frames: number; hidden: boolean; clicks: number }>();
let tray: Tray | null = null;
let statsStream: fs.WriteStream | null = null;
let statsTimer: NodeJS.Timeout | null = null;
let idleTimer: NodeJS.Timeout | null = null;
let quitting = false;
let gpuInfo: unknown = null;
const startedAt = Date.now();

function statsWrite(entry: Record<string, unknown>): void {
  if (!statsStream) return;
  statsStream.write(JSON.stringify({ t: Date.now(), label: LABEL, ...entry }) + '\n');
}

function logEvent(kind: string, data: Record<string, unknown> = {}): void {
  statsWrite({ kind: 'event', event: kind, ...data });
  // eslint-disable-next-line no-console
  console.log('[m0]', kind, JSON.stringify(data));
}

function targetFps(): number {
  if (runtime.disabled || runtime.locked || runtime.suspended) return 0;
  if (runtime.idle) return 1;
  if (runtime.battery || runtime.simulatedBattery) return Math.min(15, BASE_FPS);
  return BASE_FPS;
}

function pushState(): void {
  const payload = {
    targetFps: targetFps(),
    mode: MODE,
    disabled: runtime.disabled,
    locked: runtime.locked,
    idle: runtime.idle,
    battery: runtime.battery || runtime.simulatedBattery
  };
  for (const win of windows.values()) {
    if (!win.isDestroyed()) win.webContents.send('m0:state', payload);
  }
}

function createStageWindow(display: Display): BrowserWindow {
  const b = display.bounds;
  const opts: Electron.BrowserWindowConstructorOptions = {
    x: b.x,
    y: b.y,
    width: b.width,
    height: b.height,
    show: false,
    frame: false,
    transparent: MODE !== 'wallpaper',
    backgroundColor: MODE === 'wallpaper' ? '#000000' : '#00000000',
    hasShadow: false,
    resizable: false,
    movable: false,
    minimizable: false,
    maximizable: false,
    fullscreenable: false,
    focusable: false,
    skipTaskbar: true,
    acceptFirstMouse: true,
    roundedCorners: false,
    title: 'aijiang-m0-' + MODE,
    webPreferences: {
      preload: PRELOAD,
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
      spellcheck: false,
      devTools: argValue('devtools', '0') === '1',
      backgroundThrottling: true,
      webSecurity: true
    }
  };

  if (MODE === 'desktop' || MODE === 'wallpaper') {
    opts.type = 'desktop';
  } else {
    // P2 置顶透明浮窗：NSPanel 风格非激活面板
    opts.type = 'panel';
  }

  const win = new BrowserWindow(opts);
  win.setMenu(null);

  if (MODE === 'floating') {
    win.setVisibleOnAllWorkspaces(true, {
      visibleOnFullScreen: VISIBLE_ON_FULLSCREEN,
      skipTransformProcessType: true
    });
    if (ALWAYS_ON_TOP) win.setAlwaysOnTop(true, FLOAT_LEVEL as 'floating');
  } else {
    // 桌面层窗口加入所有 Space，但不浮于全屏应用之上
    win.setVisibleOnAllWorkspaces(true, {
      visibleOnFullScreen: false,
      skipTransformProcessType: true
    });
    // 注意：不要调用 setAlwaysOnTop(false)，否则会把 type:'desktop' 设置的桌面层窗口级别重置为 normal(0)。
  }

  if (MODE !== 'wallpaper') {
    win.setIgnoreMouseEvents(true, { forward: true });
    ignoreMouseByWin.set(win.webContents.id, true);
  } else {
    ignoreMouseByWin.set(win.webContents.id, false);
  }

  win.on('closed', () => {
    windows.delete(display.id);
  });
  win.webContents.on('render-process-gone', (_e, details) => {
    logEvent('render-process-gone', { reason: details.reason, exitCode: details.exitCode });
  });
  win.webContents.on('console-message', (_e, level, message) => {
    if (level >= 2) logEvent('renderer-console', { message });
  });

  win.loadFile(STAGE_HTML, {
    query: {
      mode: MODE,
      display: String(display.id),
      scale: String(display.scaleFactor),
      layout: LAYOUT
    }
  });

  win.once('ready-to-show', () => {
    if (!runtime.disabled) {
      win.showInactive();
      // 实测发现桌面层窗口有时会被系统内缩 3px/2px，显示后强制对齐屏幕 bounds
      win.setBounds({ x: b.x, y: b.y, width: b.width, height: b.height });
      logEvent('window-shown', { display: display.id, bounds: b, actualBounds: win.getBounds(), type: MODE });
    }
    pushState();
  });

  windows.set(display.id, win);
  return win;
}

function createAllWindows(): void {
  for (const display of screen.getAllDisplays()) {
    createStageWindow(display);
  }
}

function destroyAllWindows(): void {
  for (const win of windows.values()) {
    if (!win.isDestroyed()) win.destroy();
  }
  windows.clear();
  ignoreMouseByWin.clear();
  rendererInfo.clear();
}

function setDisabled(disabled: boolean): void {
  if (runtime.disabled === disabled) return;
  runtime.disabled = disabled;
  if (disabled) {
    logEvent('disable', { note: 'destroying stage windows; desktop returns to system wallpaper' });
    destroyAllWindows();
  } else {
    logEvent('enable', { note: 'recreating stage windows' });
    createAllWindows();
  }
  updateTray();
}

let lastDisplaySig = '';
function displaySignature(): string {
  return screen
    .getAllDisplays()
    .map((d) => d.id + ':' + d.bounds.x + ',' + d.bounds.y + ',' + d.bounds.width + ',' + d.bounds.height + '@' + d.scaleFactor)
    .join('|');
}

function rebuildForDisplays(reason: string): void {
  const sig = displaySignature();
  // macOS 27 + Electron 45 实测：创建桌面层窗口本身会触发 display-metrics-changed（屏幕几何未变），
  // 若不做去抖会无限重建窗口。这里只在显示器布局真正变化时重建。
  if (sig === lastDisplaySig) {
    logEvent('display-change-ignored', { reason, sig });
    return;
  }
  lastDisplaySig = sig;
  logEvent('display-change', { reason, displays: screen.getAllDisplays().map((d) => ({ id: d.id, bounds: d.bounds, scale: d.scaleFactor })) });
  if (runtime.disabled) return;
  destroyAllWindows();
  createAllWindows();
}

function updateTray(): void {
  if (!tray) return;
  const menu = Menu.buildFromTemplate([
    {
      label: '停用角色（恢复本机原壁纸）',
      type: 'checkbox',
      checked: runtime.disabled,
      click: (item) => setDisabled(item.checked)
    },
    { type: 'separator' },
    { label: '模式：' + MODE, enabled: false },
    { label: '当前目标帧率：' + targetFps() + ' fps', enabled: false },
    { type: 'separator' },
    { label: '退出并清理窗口', click: () => app.quit() }
  ]);
  tray.setContextMenu(menu);
  tray.setToolTip('AI 酱壁纸 M0 原型（' + MODE + '）');
}

function setupTray(): void {
  if (NO_TRAY) return;
  // 16x16 模板图标（程序生成，非第三方素材）
  const icon = nativeImage.createFromDataURL(
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAYAAABzenr0AAAAxUlEQVR42u2W6w3DIAyEI8boAB3AA2Qlz8ECzMEC7MEEWSN1pKsUVW0qiCM7Eid9fxBgOJvHNA0N3VQPgYQZENouVUAwFpKQhQIy2hh9gnbwJybfAi3C+oMFfRhjVLTZG4V6EPiTijGksfP4Z9dHbsQzTgRYWTuC753g3pqYkc/1JBlzNYs7rf+WCu4550kh+JvUek+Qkv37NFBr/oviAkprHZgvwDwF5kVofgxdXETmV7H5Y+TiOXbxIXHxJXPxKR0aukQvZ8E5sGO7cgUAAAAASUVORK5CYII='
  );
  icon.setTemplateImage(true);
  tray = new Tray(icon);
  updateTray();
}

function registerShortcuts(): void {
  const shortcuts: Array<[string, () => void]> = [
    ['CommandOrControl+Alt+P', () => setDisabled(!runtime.disabled)],
    ['CommandOrControl+Alt+Q', () => app.quit()]
  ];
  for (const [accelerator, handler] of shortcuts) {
    try {
      const ok = globalShortcut.register(accelerator, handler);
      logEvent('shortcut', { accelerator, registered: ok });
    } catch (err) {
      logEvent('shortcut-error', { accelerator, error: String(err) });
    }
  }
}

function collectSample(): void {
  const metrics = app.getAppMetrics();
  let cpu = 0;
  let memKB = 0;
  const procs = metrics.map((m) => {
    cpu += m.cpu.percentCPUUsage;
    memKB += m.memory.workingSetSize;
    return {
      type: m.type,
      pid: m.pid,
      cpu: Number(m.cpu.percentCPUUsage.toFixed(2)),
      memMB: Number((m.memory.workingSetSize / 1024).toFixed(1))
    };
  });
  const winInfo = Array.from(windows.entries()).map(([displayId, win]) => ({
    displayId,
    bounds: win.isDestroyed() ? null : win.getBounds(),
    visible: win.isDestroyed() ? false : win.isVisible(),
    ignoreMouse: ignoreMouseByWin.get(win.webContents.id) ?? null,
    ...(rendererInfo.get(win.webContents.id) || { fps: -1, frames: -1, hidden: null, clicks: 0 })
  }));
  statsWrite({
    kind: 'sample',
    state: { ...runtime, targetFps: targetFps() },
    cpuPercent: Number(cpu.toFixed(2)),
    memMB: Number((memKB / 1024).toFixed(1)),
    procs,
    windows: winInfo,
    displays: screen.getAllDisplays().map((d) => ({ id: d.id, bounds: d.bounds, scaleFactor: d.scaleFactor }))
  });
}

function startStats(): void {
  if (!STATS) return;
  const abs = path.resolve(STATS);
  fs.mkdirSync(path.dirname(abs), { recursive: true });
  statsStream = fs.createWriteStream(abs, { flags: 'a' });
  statsWrite({
    kind: 'meta',
    electron: process.versions.electron,
    chrome: process.versions.chrome,
    node: process.versions.node,
    os: os.release(),
    arch: process.arch,
    mode: MODE,
    baseFps: BASE_FPS,
    idleSec: IDLE_SEC,
    activation: ACTIVATION,
    floatLevel: FLOAT_LEVEL,
    alwaysOnTop: ALWAYS_ON_TOP,
    visibleOnFullscreen: VISIBLE_ON_FULLSCREEN,
    hittest: HITTEST,
    displays: screen.getAllDisplays().map((d) => ({ id: d.id, bounds: d.bounds, scaleFactor: d.scaleFactor, internal: d.internal })),
    gpuFeatureStatus: app.getGPUFeatureStatus()
  });
  app.getGPUInfo('basic').then((info) => {
    gpuInfo = info;
    statsWrite({ kind: 'gpu-info', info });
  }).catch((err) => statsWrite({ kind: 'gpu-info-error', error: String(err) }));

  statsTimer = setInterval(collectSample, 5000);
  collectSample();
}

app.whenReady().then(() => {
  app.setActivationPolicy(ACTIVATION);
  app.setName('AijiangM0');

  logEvent('app-ready', { mode: MODE, electron: process.versions.electron, displays: screen.getAllDisplays().length });

  // ---- IPC ----
  ipcMain.handle('m0:get-config', () => ({ mode: MODE, fps: BASE_FPS, idleSec: IDLE_SEC, hittest: HITTEST }));
  ipcMain.handle('m0:cursor', () => screen.getCursorScreenPoint());
  ipcMain.on('m0:hit', (event, hit: boolean) => {
    const win = BrowserWindow.fromWebContents(event.sender);
    if (!win || win.isDestroyed()) return;
    const id = win.webContents.id;
    const ignore = !hit;
    if (ignoreMouseByWin.get(id) === ignore) return;
    ignoreMouseByWin.set(id, ignore);
    if (MODE !== 'wallpaper') win.setIgnoreMouseEvents(ignore, { forward: true });
    logEvent('mouse-mode', { ignore, hit });
  });
  ipcMain.on('m0:fps', (event, fps: number, frames: number, hidden: boolean) => {
    const id = event.sender.id;
    const cur = rendererInfo.get(id) || { fps: 0, frames: 0, hidden: false, clicks: 0 };
    cur.fps = fps;
    cur.frames = frames;
    if (cur.hidden !== hidden) {
      logEvent('renderer-visibility', { hidden });
      cur.hidden = hidden;
    }
    rendererInfo.set(id, cur);
  });
  ipcMain.on('m0:click', (event, x: number, y: number) => {
    const id = event.sender.id;
    const cur = rendererInfo.get(id) || { fps: 0, frames: 0, hidden: false, clicks: 0 };
    cur.clicks += 1;
    rendererInfo.set(id, cur);
    logEvent('renderer-click', { x, y, clicks: cur.clicks });
  });
  ipcMain.on('m0:log', (_event, message: string) => logEvent('renderer-log', { message }));

  // ---- 系统事件 ----
  powerMonitor.on('lock-screen', () => {
    runtime.locked = true;
    logEvent('lock-screen');
    pushState();
    updateTray();
  });
  powerMonitor.on('unlock-screen', () => {
    runtime.locked = false;
    logEvent('unlock-screen');
    pushState();
    updateTray();
  });
  powerMonitor.on('suspend', () => {
    runtime.suspended = true;
    logEvent('suspend');
    pushState();
  });
  powerMonitor.on('resume', () => {
    runtime.suspended = false;
    logEvent('resume', { displays: screen.getAllDisplays().length, windows: windows.size });
    pushState();
    // 唤醒后核对窗口几何是否仍与屏幕一致，不一致则重建
    for (const display of screen.getAllDisplays()) {
      const win = windows.get(display.id);
      if (win && !win.isDestroyed()) {
        const wb = win.getBounds();
        const db = display.bounds;
        if (wb.width !== db.width || wb.height !== db.height || wb.x !== db.x || wb.y !== db.y) {
          logEvent('resume-geometry-mismatch', { display: display.id, window: wb, screen: db });
          win.setBounds(db);
        }
      }
    }
  });
  powerMonitor.on('on-battery', () => {
    runtime.battery = true;
    logEvent('on-battery');
    pushState();
    updateTray();
  });
  powerMonitor.on('on-ac', () => {
    runtime.battery = false;
    logEvent('on-ac');
    pushState();
    updateTray();
  });

  screen.on('display-added', () => rebuildForDisplays('display-added'));
  screen.on('display-removed', () => rebuildForDisplays('display-removed'));
  screen.on('display-metrics-changed', () => rebuildForDisplays('display-metrics-changed'));

  idleTimer = setInterval(() => {
    const idleSec = powerMonitor.getSystemIdleTime();
    const idle = idleSec >= IDLE_SEC;
    if (idle !== runtime.idle) {
      runtime.idle = idle;
      logEvent('idle-change', { idle, idleSec });
      pushState();
      updateTray();
    }
  }, 1000);

  lastDisplaySig = displaySignature();
  if (!runtime.disabled) createAllWindows();
  setupTray();
  registerShortcuts();
  startStats();

  app.on('window-all-closed', () => {
    logEvent('window-all-closed', { quitting });
    if (quitting) app.quit();
  });
  app.on('before-quit', () => {
    quitting = true;
    logEvent('before-quit');
    destroyAllWindows();
    globalShortcut.unregisterAll();
    if (idleTimer) clearInterval(idleTimer);
    if (statsTimer) clearInterval(statsTimer);
  });
  app.on('will-quit', () => {
    try {
      statsStream?.end();
    } catch {
      /* ignore */
    }
  });
  app.on('child-process-gone', (_e, details) => {
    logEvent('child-process-gone', { type: details.type, reason: details.reason, exitCode: details.exitCode });
  });
});

process.on('uncaughtException', (err) => {
  logEvent('uncaught-exception', { message: String(err && err.stack ? err.stack : err) });
  app.exit(1);
});
process.on('SIGTERM', () => app.quit());
process.on('SIGINT', () => app.quit());
// M0 测试钩子：SIGUSR1 等价于托盘菜单「停用/启用」开关（自动化无法点击托盘菜单时使用）
process.on('SIGUSR1', () => setDisabled(!runtime.disabled));
// M0 测试钩子：SIGUSR2 模拟 lock-screen / unlock-screen 状态切换（自动化环境不能真的锁屏，否则无人输入密码解锁）
process.on('SIGUSR2', () => {
  runtime.locked = !runtime.locked;
  logEvent(runtime.locked ? 'simulated-lock' : 'simulated-unlock');
  pushState();
});
