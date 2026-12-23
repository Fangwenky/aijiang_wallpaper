# 项目推进与架构总览画布（自由画布）

> 导出图：[aijiang-roadmap-canvas.png](aijiang-roadmap-canvas.png)（1920×2448，由自由画布导出的可编辑画布渲染，PNG 978 KB）
> 生成日期：2026-12-23 · 代码基线：`main` @ 导出时项目 HEAD · 画布来源：MiniMax Code「自由画布」插件（canvas 0.8.6）

## 画布信息与打开方式

- **所在会话**：项目推进架构画布（`mvs_8c81cf6316d94b73bdc3649ee8d0d4d8`），工作目录 `/Users/wenky/Document/Project/aijiang_wallpaper`。
- **画布根帧 ID**：`e2a3b184-41fb-4b49-aa8f-722e7b57e246`（画布文档随该会话持久化保存；共 4 个构建批次，最终 `changeSeq = 6`）。
- **打开方式**：在 MiniMax Code 桌面端打开上述会话，点击工具区/右侧的「自由画布」即可查看与继续编辑。画布不是图片贴入：标题、卡片、徽标、状态色条、分组与箭头均为原生可选中的可编辑图层（卡片/徽标已按中文语义分组）。
- **再次导出**：在画布中选中根帧「AI 酱壁纸引擎 · 架构与推进总览」→ 导出 PNG（1× 即 1920×2448；本仓库的 `docs/design/aijiang-roadmap-canvas.png` 由插件 `canvas_export_png` 导出后复制而来）。

## 画布结构与信息层级

整体为 Night Glass 深色风格（底色 `#0B1020`、卡片 `#141C2F`、极光青 `#6EE7D3` / 樱粉 `#FF9FB8` 强调），按「目标 → 架构 → 路线 → 当前任务 → 待拍板」自上而下阅读：

1. **页眉与三支柱**：一句话产品目标 + 图例（已完成 / 进行中 / 待办 · 下一步 / 待拍板）+ 核心体验三支柱（整屏动态壁纸场景 / 会动的 AI 娘 / Agent 状态与陪伴养成）。
2. **01 系统架构**（整屏桌面层窗口，层级 `-2147483622`）：
   - 原生 Swift 宿主（AijiangStage 舞台窗口 + SwiftUI Night Glass 设置 6 页 / 首次引导 / 菜单栏与快捷键）；
   - WKWebView 渲染层（CSS 合成默认、透明视频 AVPlayerLayer、气泡 / Agent HUD / 好感度 / 日程 HUD，CSP `connect-src 'none'`）；
   - 动态场景渲染（设计中：Metal 单 pass 分层，先做 `aurora-night` 垂直切片）；
   - 本地角色包与角色动画运行时（进行中：角色包目录 + 动态形象素材接入）；
   - Agent 连接器（`aijiang-agent`：Claude Code hooks / Codex notify / stdio MCP / 通用状态文件 → 本机 Unix Socket + 状态文件兜底 → 5 状态 HUD / 气泡 / 好感度）；
   - 隐私与安全（默认不联网、无 TCP/UDP 监听、Key 只存 Keychain、原壁纸零触碰）。
3. **02 演进路线与任务节点**：
   - v0.1 迭代 1–6（已完成，带提交/日期）：`0610fec` → `d81cd48` → `5c59724` → `2f451d2` → `528509e` → `ebbcd4a`；
   - v0.2 迭代 7–10 + 整体验收 + 动态场景设计规范（已完成）：`066bd88` → `1de868d` → `75f9eeb` → `f30a67e` → `d7afdcc / 98869de` → `e8ccd18`（验收报告累计记作「迭代 1–10」）；
   - 进行中：「动态角色引擎与 AI 娘素材接入」；
   - 下一步（待办）：「按设计规范实现 4 个动态场景」；
   - 待用户拍板 4 项：第三方证据图去留、待机 CPU 预算处置、默认角色合规分发、视频演示包高功耗。
4. **连线（依赖 / 顺序）**：宿主 → WKWebView（桥接·配置·1s tick）；WKWebView → 动态场景（承载 CAMetalLayer）；Agent 连接器 → WKWebView（状态事件）；迭代 1→2→…→6 与 7→8→9→10→验收→设计规范；设计规范 → 下一步任务（按规范）；进行中任务 → 下一步任务（核对后启动）；待拍板 ② CPU 预算 → 下一步任务、待拍板 ③ 默认角色合规分发 → 进行中任务（约束）。

## 依据文档

- `README.md`、`docs/PLAN.md`
- `docs/design/wallpaper-engine-scenes.md`、`docs/design/ui-redesign.md`
- `docs/research/v0.2-acceptance.md` 与各迭代报告
- `docs/adr/0001`–`0012`

> 说明：画布内容只使用仓库现有事实与状态（已完成节点带 commit/日期）；「v0.2 迭代 7–10 + 整体验收」按仓库实际提交顺序整理，并在泳道标题注明验收报告累计口径「迭代 1–10」。
