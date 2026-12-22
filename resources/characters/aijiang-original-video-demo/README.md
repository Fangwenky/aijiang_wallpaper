# aijiang-original-video-demo（AI 酱 · 透明视频演示角色包）

- 用途：演示**原生 `AVPlayerLayer` + HEVC with alpha（`hvc1`）透明视频播放**（ADR-0002 / ADR-0004），同时保留同一套分层 PNG 作为视频不可用时的回退层。
- 版权：**项目原创**，全部由 `scripts/generate-video-demo.swift` 用 CoreGraphics 逐帧程序绘制（全息猫耳 AI 娘）并用 `scripts/generate-video-demo.sh` 调用 ffmpeg `hevc_videotoolbox`（`pix_fmt yuva420p`、`tag hvc1`）编码；分层 PNG 复用 `aijiang-original-default` 的同款原创素材。**不包含任何第三方版权素材**，以 CC0-1.0 随项目发布。
- 视频参数：`video/aura-alpha.mp4`，160×200、8 fps、3 s 循环、243,505 字节，`mode: "replace"`（视频激活时由渲染层隐藏 PNG 主体）。
- 为什么是 160×200@8fps：本演示用于在**默认待机 30fps 渲染 + 气泡 + 好感度**环境下把视频场景压进 CPU ≤8% / 内存 ≤300 MB 硬预算（实测 320×400@15fps 10.21%、240×300@10fps 8.08% 超预算，160×200@8fps 5.71% 达标；见 [v0.1 迭代 2 报告](../../../docs/research/v0.1-iter2-bubble-affection-video.md)）。用户自备更高分辨率/帧率素材时请按同一方法复测，预算不放宽。
- 回退：`--no-video`、视频文件缺失、文件无效或解码失败时自动回退到分层 PNG 并记录 `video-fallback`；非 `standby`（空闲/锁屏/遮挡/暂停/停用等）时视频暂停解码。
- 用法：`bash scripts/run-stage.sh --character aijiang-original-video-demo`（默认仍是桌面层窗口；不要用 `--level floating` 作为日常形态）。

重新生成视频素材（需要本机 ffmpeg，仅开发期生成用）：

```bash
bash scripts/generate-video-demo.sh
```

格式规范见 [docs/character-pack-format.md](../../../docs/character-pack-format.md)。
