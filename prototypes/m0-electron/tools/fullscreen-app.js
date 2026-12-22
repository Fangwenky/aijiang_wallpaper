// M0 测试辅助：一个普通 Electron 全屏应用，用来验证桌面层/浮窗在「全屏应用」空间下的表现。
const { app, BrowserWindow } = require('electron');
app.whenReady().then(() => {
  const win = new BrowserWindow({
    width: 900,
    height: 640,
    backgroundColor: '#1d3a6b',
    title: 'M0 Fullscreen Test App'
  });
  const html = '<!doctype html><html><body style="margin:0;height:100vh;background:linear-gradient(160deg,#1d3a6b,#5a2a6b);color:#fff;font:600 44px -apple-system,sans-serif;display:flex;align-items:center;justify-content:center">M0 Fullscreen Test App</body></html>';
  win.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(html));
  win.once('ready-to-show', () => {
    win.show();
    setTimeout(() => {
      win.setFullScreen(true);
      console.log('FS_REQUESTED');
    }, 500);
  });
  win.on('enter-full-screen', () => console.log('ENTER_FULLSCREEN'));
  win.on('leave-full-screen', () => console.log('LEAVE_FULLSCREEN'));
});
