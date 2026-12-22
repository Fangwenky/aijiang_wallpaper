// M0 原型 preload：只通过 contextBridge 暴露最小 typed API。
// 安全验收项 S1/S2：contextIsolation + sandbox + 无 nodeIntegration，渲染进程拿不到 Node。
import { contextBridge, ipcRenderer } from 'electron';

export interface M0Config {
  mode: 'desktop' | 'floating' | 'wallpaper';
  fps: number;
  idleSec: number;
  hittest: boolean;
}

export interface M0State {
  targetFps: number;
  mode: string;
  disabled: boolean;
  locked: boolean;
  idle: boolean;
  battery: boolean;
}

contextBridge.exposeInMainWorld('m0', {
  getConfig: (): Promise<M0Config> => ipcRenderer.invoke('m0:get-config'),
  cursor: (): Promise<{ x: number; y: number }> => ipcRenderer.invoke('m0:cursor'),
  setHit: (hit: boolean): void => ipcRenderer.send('m0:hit', hit),
  reportFps: (fps: number, frames: number, hidden: boolean): void =>
    ipcRenderer.send('m0:fps', fps, frames, hidden),
  reportClick: (x: number, y: number): void => ipcRenderer.send('m0:click', x, y),
  log: (message: string): void => ipcRenderer.send('m0:log', message),
  onState: (cb: (state: M0State) => void): void => {
    ipcRenderer.on('m0:state', (_event, state: M0State) => cb(state));
  }
});
