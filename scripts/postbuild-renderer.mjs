// Vite 产出 index.html 默认是 <script type="module" crossorigin> 与 <link crossorigin>；
// 在 WKWebView 的 file:// 下模块脚本会受同源策略限制。我们已用 IIFE 单包构建，
// 这里把入口改为普通 defer 脚本并移除 crossorigin，保持纯本地 file:// 可加载且不启用任何远程来源。
import { readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

const indexPath = resolve(import.meta.dirname, '../packages/renderer/dist/index.html');
let html = readFileSync(indexPath, 'utf8');
html = html.replace(/<script type="module" crossorigin src="([^"]+)"><\/script>/g, '<script defer src="$1"></script>');
html = html.replace(/<link rel="stylesheet" crossorigin href="([^"]+)">/g, '<link rel="stylesheet" href="$1">');
html = html.replace(/ crossorigin/g, '');
if (/type="module"|crossorigin/.test(html)) {
  console.error('postbuild-renderer: index.html still references module/crossorigin');
  process.exit(1);
}
if (!/<script defer src="\.\/assets\/stage-[^"]+\.js"><\/script>/.test(html)) {
  console.error('postbuild-renderer: stage entry script tag not found');
  process.exit(1);
}
if (/https?:\/\//.test(html)) {
  console.error('postbuild-renderer: index.html references remote URLs');
  process.exit(1);
}
writeFileSync(indexPath, html);
console.log('postbuild-renderer: index.html normalized for file:// IIFE stage');
