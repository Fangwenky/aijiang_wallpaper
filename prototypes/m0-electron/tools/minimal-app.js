// M0 基线：最小 Electron 透明空窗口，用于测 Electron 固定内存/CPU 下限。
const { app, BrowserWindow, screen } = require('electron');
app.whenReady().then(() => {
  const d = screen.getPrimaryDisplay().bounds;
  const win = new BrowserWindow({
    x: d.x, y: d.y, width: d.width, height: d.height, show: false, frame: false, transparent: true,
    backgroundColor: '#00000000', hasShadow: false, focusable: false, type: 'desktop',
    webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true }
  });
  win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: false, skipTransformProcessType: true });
  win.loadURL('data:text/html,<body style="margin:0;background:transparent"></body>');
  win.once('ready-to-show', () => win.showInactive());
  console.log('MINIMAL_READY');
});
process.on('SIGTERM', () => app.quit());
