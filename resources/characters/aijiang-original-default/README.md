# aijiang-original-default（AI 酱 · 原创占位角色包）

- 格式：AI 酱角色包 v1（`format: "aijiang-character"`, `formatVersion: 1`），规范见 [docs/character-pack-format.md](../../../docs/character-pack-format.md)。
- 版权：**项目原创占位形象**，全部由 `scripts/generate-character.swift` 使用系统 CoreGraphics 程序绘制（几何/扁平风格：靛紫短发、琥珀星形发夹、薄荷青连衣裙、头顶光环），不包含任何第三方受版权保护的角色、模型、字体或音轨；以 CC0-1.0 随项目发布。
- 图层：600×760 透明 PNG（8+1 层：阴影 / 后发 / 身体 / 头 / 面部细节 / 双眼睁闭变体 / 前发 / 光环），由 `character.json` 的 `layers` 按 `z` 叠放。
- 参数动画：`motions` 定义呼吸、摇摆、眨眼（含概率双眨）、点击反馈（跳起 + 挤压 + 爱心）；各图层的 `motion.breathe / motion.sway` 是权重。
- 可切换：宿主命令行 `--character aijiang-original-default`，或菜单栏「角色」子菜单选择（写入 `~/Library/Application Support/Aijiang/config.json`）。

重新生成素材：

```bash
swift scripts/generate-character.swift resources/characters/aijiang-original-default/layers
```

> 透明视频（HEVC with alpha，`video` 字段）已在格式中预留，原生 `AVPlayerLayer` 播放实现按 PLAN 标注放入下一迭代。
