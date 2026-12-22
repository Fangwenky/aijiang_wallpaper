#!/usr/bin/env node
// 冒烟测试：启动桌面层模式 4 秒，确认窗口已显示、渲染进程就绪、并生成 stats 文件后优雅退出。
// 用法：node scripts/smoke.mjs
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const electronName = process.platform === 'darwin' ? 'dist/Electron.app/Contents/MacOS/Electron' : 'dist/electron';
const electron = path.join(dir, 'node_modules/electron', electronName);
const stats = path.join(dir, 'artifacts/smoke.jsonl');
fs.mkdirSync(path.dirname(stats), { recursive: true });
fs.rmSync(stats, { force: true });

const child = spawn(electron, ['.', '--mode=desktop', '--label=smoke', '--stats=' + stats, '--idle-sec=600', '--no-tray'], {
  cwd: dir,
  stdio: ['ignore', 'pipe', 'pipe']
});
let out = '';
child.stdout.on('data', (d) => (out += d.toString()));
child.stderr.on('data', (d) => (out += d.toString()));

await new Promise((r) => setTimeout(r, 4500));
child.kill('SIGTERM');
await new Promise((r) => setTimeout(r, 1200));

const lines = fs.existsSync(stats) ? fs.readFileSync(stats, 'utf8').trim().split('\n').map((l) => JSON.parse(l)) : [];
const events = lines.filter((l) => l.kind === 'event').map((l) => l.event);
const ok = events.includes('window-shown') && lines.some((l) => l.kind === 'sample') && out.includes('renderer-ready');
console.log(JSON.stringify({ ok, events: events.slice(0, 12), samples: lines.filter((l) => l.kind === 'sample').length }, null, 2));
process.exit(ok ? 0 : 1);
