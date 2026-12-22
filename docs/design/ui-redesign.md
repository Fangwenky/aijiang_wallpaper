# AI 酱壁纸引擎 · UI/UX 改版设计规范（UI Redesign）

> 版本：v1（2026-12-23）｜作者角色：设计负责人 + 前端/原生实现顾问
> 对应产品文档：[docs/product/prd-review.md](../product/prd-review.md)
> 适用范围：主设置窗口、首次启动引导与空状态、菜单栏、壁纸气泡 / Agent 状态 HUD / 好感度反馈、壁纸主题切换、统一反馈与动效、可选声音原则。
> 硬约束（每条方案都需遵守）：设置/引导为普通 level 0 窗口（不置顶、不常驻浮层）；壁纸相关元素全部是桌面层窗口内的 WKWebView DOM（不新开窗口、`pointer-events:none`、不进入命中掩码）；不改系统壁纸设置/文件；不引入第三方字体/图片/音频；`config.json` schema v3 保持不变（UI 偏好另存 `ui-state.json`）；待机 CPU 均值 ≤8%、RSS ≤300 MB；测试不移动鼠标、不注入系统级键鼠。

---

## 1. 设计目标与原则

**关键词：夜航玻璃（Night Glass）**——像极光夜里的磨砂玻璃面板：深色底、轻透材质、一处克制的主题高光色、大字距和足够留白。让人感觉「安静、高级、和壁纸是一套东西」。

1. **壁纸第一，界面退后**：设置/引导只用深色玻璃与中性文字，把「亮色」留给主题和角色；界面里不出现花哨插画。
2. **一屏一件事**：每个页面 ≤3 张卡片，首屏只放最高频操作；不要求用户读说明书。
3. **主题联动的单一强调色**：界面强调色不写死，跟随当前壁纸主题（极光青 / 樱粉），气泡、HUD、选中态、进度条同源。
4. **所有变化有回应**：点击有 hover/press，保存有 Toast，切换有 180–300ms 过渡，但不超过 300ms（不拖沓）。
5. **可访问性**：正文对比度 ≥ 4.5:1；支持 Reduce Motion / Reduce Transparency（降级为实色与淡入淡出，不省略状态变化）。
6. **性能不装饰**：壁纸层只用 `transform`/`opacity` 动画；`backdrop-filter` 仅用于气泡和 HUD 小面积；设置窗口关闭即停止预览动画。

---

## 2. 设计语言（Design Tokens）

### 2.1 色彩体系

**基础中性色（深色优先，P0 仅深色；跟随主题强调色）**

| Token | 值 | 用途 |
| --- | --- | --- |
| `bg.canvas` | `#070B1A` | 窗口最底衬色（材质背后的兜底） |
| `bg.material` | `NSVisualEffectView(.underWindowBackground)` + 覆盖 `rgba(9,14,32,0.72)`（等效 CSS `backdrop-filter: blur(30px) saturate(1.4)`） | 窗口/侧栏玻璃底 |
| `bg.card` | `rgba(255,255,255,0.045)`（叠在玻璃上） | 卡片、分组容器 |
| `bg.card.hover` | `rgba(255,255,255,0.075)` | 卡片/列表项 hover |
| `bg.input` | `rgba(255,255,255,0.06)` | 输入框、下拉、命令框 |
| `bg.elevated` | `rgba(16,22,44,0.92)` | Toast、引导卡、浮层（非置顶窗内的浮层） |
| `stroke.subtle` | `rgba(255,255,255,0.08)` | 卡片描边、分割线 |
| `stroke.strong` | `rgba(255,255,255,0.16)` | 输入框描边、hover 描边 |
| `stroke.focus` | `accent @ 0.8` | 键盘焦点环（2px 外描边） |
| `text.primary` | `#F4F7FF` | 标题、正文主色 |
| `text.secondary` | `#B8C2E0` | 说明、副标题（对比度 ≥ 7:1 on `#0B1126`） |
| `text.tertiary` | `#7E89AD` | 占位符、次要元信息 |
| `text.onAccent` | `#06231F` | 强调色按钮上的文字 |

**主题强调色（由当前壁纸主题动态注入 `--accent`）**

| Token | 极光星夜 `aurora-night` | 樱色晨曦 `sakura-dawn` | 用途 |
| --- | --- | --- | --- |
| `accent` | `#6EE7D3`（基于主题 `accent #58e6c8` 提亮） | `#FF9FB8`（主题 `accent #ff9fb8`） | 选中态、开关、滑杆、主按钮、进度条、气泡/HUD 点缀 |
| `accent.soft` | `rgba(110,231,211,0.14)` | `rgba(255,159,184,0.16)` | 选中背景、徽标底 |
| `accent.glow` | `rgba(110,231,211,0.28)` | `rgba(255,159,184,0.30)` | 选中卡外发光、进度条光晕 |
| `accent.gradient` | `linear-gradient(135deg,#58E6C8 0%,#6FA8FF 100%)` | `linear-gradient(135deg,#FF9FB8 0%,#FFD6A5 100%)` | 进度条填充、头像环、引导页装饰 |
| `accent.inkOnDark` | `#6EE7D3` | `#FF9FB8` | 深色底上的强调文字 |

**语义状态色（Agent 状态 / 反馈共用）**

| 状态 | Token | 值 | 说明 |
| --- | --- | --- | --- |
| 思考中 thinking | `state.thinking` | `#6EE7D3` | 呼吸脉冲 1.6s |
| 执行工具 running_tool | `state.running` | `#7FB4FF` | 静态点 + 横幅流光（可选） |
| 等待确认 waiting_approval | `state.waiting` | `#FFC66D` | 边框高亮 + 脉冲 1.2s（需注意） |
| 完成 done | `state.done` | `#5BE49B` | 淡出前停留 2.4s |
| 出错 error | `state.error` | `#FF7A8A` | 停留 5s，可轻微抖动 1 次 |
| 待机 idle | `state.idle` | `#8A93B2` | 仅设置页显示 |
| 警告 banner | `warn.bg / warn.stroke / warn.text` | `rgba(255,198,109,0.12)` / `rgba(255,198,109,0.35)` / `#FFD08F` | 降级提示 |
| 成功 toast | `success` | `#5BE49B` | Toast 图标 |
| 危险 | `danger` | `#FF7A8A` | 重置类操作 |

**壁纸主题参考色（沿用 `WallpaperTheme.swift`，供缩略图渐变与材质呼应，不改动）**

| 主题 | skyTop | skyMid | skyBottom | accent |
| --- | --- | --- | --- | --- |
| 极光星夜 `aurora-night` | `#060A1C` | `#18244F` | `#2B356B` | `#58E6C8` |
| 樱色晨曦 `sakura-dawn` | `#5F7FC4` | `#F4B8C8` | `#FFF0DA` | `#FF9FB8` |

> 主题卡缩略图渐变：极光 `linear-gradient(160deg,#060A1C 0%,#18244F 55%,#2B356B 100%)` 叠加青色光带；樱色 `linear-gradient(160deg,#5F7FC4 0%,#F4B8C8 60%,#FFF0DA 100%)`。不使用任何第三方图片。

### 2.2 字体层级

字体只用系统字体：`SF Pro`（`Font.system` / `-apple-system`）+ 中文回退 `PingFang SC`；等宽用 `SF Mono` / `monospacedDigitSystemFont`。**不引入任何第三方字体。**

| Token | 字号 / 行高 | 字重 | 字距 | 用途 |
| --- | --- | --- | --- | --- |
| `type.display` | 28 / 34 px | Semibold 600 | -0.2px | 引导页大标题 |
| `type.title` | 22 / 28 px | Semibold 600 | -0.1px | 设置页标题、引导步骤标题 |
| `type.section` | 15 / 20 px | Semibold 600 | 0 | 卡片标题、分区标题 |
| `type.body` | 13 / 20 px | Regular 400 | 0 | 正文、选项名称 |
| `type.body.strong` | 13 / 20 px | Medium 500 | 0 | 行标题、按钮文字 |
| `type.label` | 12.5 / 18 px | Medium 500 | 0 | 字段标签、侧栏项 |
| `type.caption` | 11.5 / 16 px | Regular 400 | 0.1px | 说明、次要信息（不低于 11.5px） |
| `type.mono` | 11.5 / 17 px | Regular 400 | 0 | 路径、命令、端口等技术文本 |
| `type.numeral` | 13 / 20 px | Semibold 600 | tabular | 好感度数字、帧率等 |

> 现有设置窗口 12px 说明 + 13px 分区标题在 620px 窄窗里显得密；新方案正文统一 13px、说明最低 11.5px 且单行不超过 44 个中文字符（约 520px 内容宽）。

### 2.3 圆角 / 间距 / 阴影 / 材质

**圆角**

| Token | 值 | 用途 |
| --- | --- | --- |
| `radius.xs` | 6 px | 徽标、状态点多选、快捷键键帽 |
| `radius.sm` | 8 px | 输入框、下拉、小按钮 |
| `radius.md` | 12 px | 卡片内列表项、空态块、Banner |
| `radius.lg` | 16 px | 内容卡片、气泡 |
| `radius.xl` | 20 px | 主预览框、引导卡 |
| `radius.pill` | 999 px | 按钮（主/胶囊）、HUD 胶囊、Toast、开关 |

**间距（4pt 基准）**：`space-1` 4 / `space-2` 8 / `space-3` 12 / `space-4` 16 / `space-5` 20 / `space-6` 24 / `space-7` 32 / `space-8` 40。
- 页面外边距：左右 28px，上下 24px。
- 卡片内边距：20px（紧凑卡片 16px）。
- 卡片间距：16px；卡片内行间距：12px；标签与控件间距 8px。
- 侧栏宽 196px；侧栏项高 36px、圆角 10px、左右内边距 12px、图标 16px、图标与文字间距 10px。
- 侧栏与内容区间距 0（侧栏自带右描边 `stroke.subtle`），内容区左右内边距 28px。
- 控件最小点击热区：28px 高（滑杆/开关），按钮 30px 高（标准）/ 34px（主按钮）。

**阴影**

| Token | 值 | 用途 |
| --- | --- | --- |
| `shadow.card` | 无（用 `stroke.subtle` + 底色分层） | 卡片保持扁平克制 |
| `shadow.preview` | `0 20px 60px rgba(0,0,0,0.50), 0 0 0 1px rgba(255,255,255,0.08)` | 主预览框 |
| `shadow.toast` | `0 12px 32px rgba(0,0,0,0.45)` | Toast、引导浮层 |
| `shadow.bubble` | `0 10px 28px rgba(0,0,0,0.38)` | 壁纸气泡 |
| `glow.selected` | `0 0 0 2px var(--accent), 0 0 24px var(--accent.glow)` | 选中主题/角色卡 |

**模糊材质**
- 设置窗口：`NSVisualEffectView` `.underWindowBackground`（SwiftUI `.background(.ultraThinMaterial)` 之上叠加 `Color(hex:#0B1126).opacity(0.72)` 等效层）。当「降低透明度」开启：改为纯色 `#0C1228`。
- 壁纸气泡/HUD：`background: rgba(12,17,36,0.86); backdrop-filter: blur(18px) saturate(1.35);`（仅小面积元素；降级阈值与性能复测见 §9）。
- 应用内不使用大面积模糊（预览框里的壁纸本身就是动画）。

### 2.4 动效节奏与时长

| 场景 | 时长 | 曲线 | 属性 |
| --- | --- | --- | --- |
| hover 变色 | 120ms | ease-out | background/border |
| 按下缩放 | 90ms | ease-out | `scale(0.985)`（按钮） |
| 开关/选中态 | 180ms | `cubic-bezier(0.2,0.8,0.2,1)` | transform/opacity/颜色 |
| 页面切换（设置侧栏） | 180ms 淡入 + 6px 上移 | `cubic-bezier(0.2,0.8,0.2,1)` | opacity/translateY |
| 侧栏选中指示条 | 220ms（spring response 0.28, damping 0.86） | spring | 位置 |
| Toast 进/出 | 进 200ms / 停留 2.4s / 出 160ms | ease-out / ease-in | opacity + translateY(6px) |
| 引导步骤切换 | 240ms | `cubic-bezier(0.2,0.8,0.2,1)` | opacity + translateX(16px) |
| 主题切换（预览与壁纸背景） | 300ms | ease | 背景层交叉淡入（opacity） |
| 气泡进/出 | 进 180ms / 出 140ms | `cubic-bezier(0.2,0.8,0.2,1)` | opacity + translateY + scale(0.96→1) |
| HUD 胶囊进/出 | 进 200ms / 出 180ms | ease-out | opacity + translateY(-4px→0) |
| HUD 状态色切换 | 160ms | ease | background/border/dot color |
| 状态点脉冲 | 1.6s 循环（waiting 为 1.2s） | ease-in-out | opacity 1→0.45，scale 1→0.88（transform/opacity） |
| 升级卡 | 进 240ms / 停留 2.8s / 出 200ms | ease-out | opacity/translateY |
| 点击爱心 | 700ms | `cubic-bezier(0.2,0.7,0.3,1)` | translateY 0→-48px, opacity 1→0（400ms 后开始） |

**规则**：
- 所有动画时长 ≤ 300ms（循环呼吸除外）；不出现弹跳超过 1 次的弹簧。
- 只动 `transform`、`opacity`；不动 `width/height/top/left`（布局抖动会提高 CPU）。
- `prefers-reduced-motion: reduce`：所有位移改为 0 + 仅 opacity 淡入淡出；循环脉冲停止（保留静态颜色）；主题切换直接切换。
- 设置窗口关闭（`orderOut`）时停止预览动画（保持现状 `previewView.stop()`）。
- 壁纸层待机时，无 Agent、无气泡，则**没有任何持续运行的 DOM 动画**（HUD 隐藏 `display:none`，状态点不创建）。

---

## 3. 主设置窗口改造方案

### 3.1 窗口外壳与布局

```text
┌──────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●                    AI 酱壁纸 · 设置                                      │  ← 透明标题栏(全尺寸内容)，流量灯保留
├───────────────┬──────────────────────────────────────────────────────────────┤
│ ◈ 外观        │  外观                                                    24  │
│ ♡ 陪伴        │  换一张壁纸，换一位角色                                    │      │
│ ✦ Agent 联动  │                                                          │      │
│ ⬡ 隐私与数据  │  ┌────────────────────────────────────────────────────┐  │      │
│ ⓘ 关于        │  │                                                    │  │      │
│               │  │            16:10 实时预览（圆角 20）                │  │      │
│               │  │   ┌ 极光星夜 · 小酱 ┐                    ┌ 实时 ┐ │  │      │
│               │  │                                                    │  │      │
│               │  └────────────────────────────────────────────────────┘  │      │
│               │                                                          │      │
│  ─────────    │  壁纸主题                                                 │      │
│  ● 壁纸运行中 │  ┌──────────────────────┐ ┌──────────────────────┐        │
│    v0.1.0     │  │ [极光渐变缩略图 16:10]│ │ [樱色渐变缩略图 16:10] │        │
│               │  │ 极光星夜      ✓      │ │ 樱色晨曦             │        │
│               │  │ 深蓝夜空与流动极光    │ │ 暖色晨霞与飘落花瓣    │        │
│               │  └──────────────────────┘ └──────────────────────┘        │      │
│               │                                                          │      │
│               │  角色                              共 12 个 · [打开角色文件夹]│
│               │  ┌────┐┌────┐┌────┐┌────┐  ...  (横向滚动/网格)            │      │
│               │  │缩略││缩略││缩略││缩略│                                   │      │
│               │  │小酱││小克││千问││白龙│  · 内置徽标在左上、选中描边强调色    │      │
│               │  └────┘└────┘└────┘└────┘                                   │      │
│               │                                                          │      │
│               │  ▸ 高级（渲染与性能）                                     │  折叠 │
└───────────────┴──────────────────────────────────────────────────────────────┘
                                                                  [Toast 浮在内容底部居中]
```

- 默认尺寸 **920 × 620**，最小 **820 × 560**，可缩放；普通 level 0，`.managed`，`hidesOnDeactivate = false`，不置顶（保持 ADR-0005 约束）。
- `titleVisibility = .hidden` + `titlebarAppearsTransparent = true` + `styleMask` 含 `.fullSizeContentView`（保留红绿灯与窗口拖动，内容顶部留 44px 安全区）。
- 左侧导航固定 196px：图标（SF Symbols：`paintpalette` / `heart` / `sparkles` / `lock.shield` / `info.circle`）+ 文字；底部状态小卡（状态点 6px + "壁纸运行中 / 已暂停 / 已停用" + 版本号 `0.1.0`）。点击状态卡 → 展开小菜单或直接等同菜单栏摘要（P2 可不做交互，仅展示）。
- 右侧内容区：`ScrollView`（仅纵向，滚动条自动隐藏），顶部标题 22px + 副标题 12.5px secondary，下方卡片。
- 版本号单一来源：从 `StageInfo.version` 读取，去掉「v0.1 迭代 4」这类手写文案。

### 3.2 导航与页面信息架构

| 导航项 | 包含 | 首屏优先级 |
| --- | --- | --- |
| **外观**（默认选中） | 16:10 实时预览、壁纸主题卡、角色卡网格/空态、高级折叠（渲染后端、待机帧率、空闲暂停） | 最高频：换主题、换角色 |
| **陪伴** | 气泡说话（开关、频率分段、显示时长、自定义折叠）、台词包（当前来源、选择/恢复默认）、好感度（等级、进度条、统计、重置） | 次高频 |
| **Agent 联动** | 当前状态卡、5 状态图例、三步接入卡（命令框 + 复制）、摘要开关、连接器详情折叠（Socket 路径/状态文件目录/权限） | 核心差异点 |
| **隐私与数据** | 三句结论卡（不联网/不存密钥/只记四样）、数据位置卡（打开文件夹）、完整说明折叠 | 建立信任 |
| **关于** | 应用标识、版本、一句话定位、项目地址、MIT 与素材说明、重新查看引导（P1）、检查更新（P2） | 低频 |

### 3.3 外观页（重点）

**布局**（内容宽 = 920 − 196 − 56 = 668px；最小宽 820 时 568px，预览与卡片自适应）

1. **主预览框**：16:10，圆角 20，宽 100%、高 = 宽 × 0.625（典型 668×418）；内嵌现有 `WallpaperPreviewView`（实时主题动画 + 当前角色，按 canvas 宽高比与自绘壁纸显示规则绘制，**复用其缩略解码与大图缓存逻辑**）。
   - 左下角悬浮标签（pill，圆角 999，高 28，padding 0 12，bg `rgba(8,12,28,0.66)` + blur 16px，文字 12px primary）：`极光星夜 · 小酱`。
   - 右上角悬浮小标签：`● 实时预览`（状态点用当前主题 `accent`，12px）。
   - 预览框每次页面显示时运行，切到其它页/关闭窗口时停止动画（省电）。
2. **壁纸主题**（Section 标题 15px，右端可放「共 2 套」12.5px tertiary）：
   - 卡片 2 列，间距 16；每卡 16:10 缩略图（圆角 12，渐变按 §2.1，叠加极简光带/月晕/花瓣线条 SVG 或 Core Animation 静态图）+ 文字区（名称 13.5 semibold、描述 11.5 secondary 一行截断）。
   - 选中：`glow.selected`（2px accent 描边 + 外发光）、右上角 20px 圆形勾选徽标（accent 底 + `text.onAccent` 勾）、卡片 hover `bg.card.hover`。
   - 点击即切换：调 `updateWallpaperTheme(id)` → 预览与壁纸背景 300ms 交叠淡入 → Toast「已切换壁纸主题：樱色晨曦」。
3. **角色**（Section 标题 + 右侧计数与按钮 `打开角色文件夹`）：
   - 网格：`adaptive(min 92px)`，间距 12；每张角色卡 **92×116** 圆角 12，底 `bg.card`，内放角色缩略图（高 88px，底部对齐，按 canvas 比例 contain；缩略图来源：优先预缩放缓存，生成 ≤192px 缩略图并内存 `NSCache`，后台队列加载，占位为渐变底 + 角色名首字）。
   - 卡片下方名称 12px medium，超出一行截断；左上角 16px 高徽标：「内置」（`rgba(255,255,255,0.12)` 底）或「本地」（`accent.soft` 底 + accent 字）。
   - 选中：2px accent 描边 + 勾选徽标 + 名称变 accent；hover 轻微上浮 `translateY(-2px)` 120ms。
   - 点击即切换：Toast「已换成 小克」；切换期间卡片显示 16px 旋转指示（最多 400ms 内完成，超时提示稍候）。
   - **空状态**（本地目录无任何可用本地包时，显示在网格下方）：
     ```text
     ┌ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┐
     │  ⬚ 还没有添加本地角色包（当前使用内置原创角色「小酱」）        │
     │  把角色包文件夹放进「角色」目录后，点「重新扫描」即可出现。    │
     │  [打开角色文件夹]  [重新扫描]  查看角色包格式 →              │
     └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ┘
     ```
     空态卡：圆角 14，虚线描边 `1px rgba(255,255,255,0.14)`（SwiftUI `StrokeStyle(dash:[5,4])`），内边距 20，图标 24px secondary。
   - **被拒绝的包**（若有）：卡片下方折叠行 `▸ 1 个角色包未加载（查看原因）`，展开列出「目录名 — 中文原因」（如「缺少 character.json」「图片格式不支持」「宽高比与画布不一致」，由现有校验 reason 映射成中文）。
4. **高级（渲染与性能）**：默认折叠的 DisclosureGroup 卡片（标题 13px medium + 右侧「高级」caption）；展开内容：
   - 渲染方式：分段控件「自动推荐 / CSS 合成 / WebGL 实验 / Canvas2D 实验」（映射原 `auto/css/pixi/canvas`），下方 caption「默认即可；WebGL 在部分机器上耗电更高」。
   - 待机流畅度：分段「省电 15 / 标准 30 / 流畅 60」，caption「越高越顺滑，也越耗电；电池供电时自动降到 15」。
   - 空闲自动暂停：数字步进器「空闲 60 秒后暂停动画」（保持 schema 字段）。
   - 保持所有原配置字段与校验范围不变。

### 3.4 陪伴页

1. **气泡说话** 卡片：
   - 首行：开关「偶尔说说话」+ 右侧「试试看」按钮（P1：触发一条气泡；P0 可省略）。
   - 说话频率：分段控件「少（45–110 秒）/ 适中（28–70 秒）/ 多（15–40 秒）」，默认命中现有配置值；点击即保存并 Toast「已保存：偶尔说说话 · 适中」。
   - 显示时长：滑杆 2.0–8.0 秒（步进 0.5，默认 4.0s），右侧等宽数值。
   - 「自定义间隔…」折叠：原三个数字框（最小/最大/冷却）改为步进输入 + 校验文案（内联红色 11.5px，不再用底部一闪而过的提示）。
2. **台词** 卡片：
   - 当前来源：显示「使用角色自带台词」或文件名（不展示整条绝对路径；路径放 tooltip/复制）。
   - 按钮：`选择台词包…`（次要）、`恢复默认`（文字按钮，覆盖存在时才显示）。选择后 Toast「已更换台词包」。
3. **好感度** 卡片：
   - 上半：左侧圆形等级环（44px，环宽 3px，进度 = `xpInLevel/xpNeeded`，accent 渐变）+ 中央 `Lv.3` 13px 数字；右侧：标题「小酱的好感度」13.5 semibold + 进度条（高 6px，圆角 999，轨道 `rgba(255,255,255,0.10)`，填充 accent 渐变）+ 下一条 `120 / 180 XP · 还差 60 XP 升级` 11.5 secondary。
   - 下半：三列统计（互动次数 / 陪伴分钟 / 累计 XP），每列数值 15px semibold 数字 + 标签 11.5 secondary。
   - 底部右对齐：`重置好感度…` 危险文字按钮（仅 hover 变 danger 色），点击沿用现有确认弹窗文案「重置好感度？」「重置,取消」。

### 3.5 Agent 联动页

1. **状态卡**（顶部）：
   - 左侧状态点 10px（颜色按 §2.1 状态色）+ 主文案：
     - 正常待机：「已就绪 · 等待 Agent 任务」13.5 semibold；副文案「连接着本机 Agent 工具，有任务时壁纸上会出现状态提示」11.5 secondary。
     - 活跃：「Claude Code · 正在执行 Bash」+ 副文案「1 个进行中 · 2 个会话」。
     - 降级（socket 失败）：「已就绪（备用模式）」+ 黄色 Banner 文案「本机通道未启动，已自动改用备用方式，不影响使用」。
   - 右侧可显示「最近更新 12:34」11.5 tertiary。
2. **状态图例**（5 个小胶囊横排，每个：点 + 名称）：
   `● 思考中` `● 执行工具` `● 等待确认` `● 完成` `● 出错`，颜色对应 §2.1；下方 caption「等待确认时会轻微闪动提醒」。
3. **接入 Claude Code** 卡片（三步）：
   - 步骤指示：① 复制命令 ② 在终端执行 ③ 回到壁纸看效果（每步前 20px 圆形序号，完成步骤可显示 ✓）。
   - 命令框：圆角 8，`bg.input`，`type.mono` 11.5px，最大高 96px 可滚动，右侧/下方 `复制命令` 主按钮（accent 底 + `text.onAccent`），复制后按钮文字 1.8s 变「已复制 ✓」+ Toast「命令已复制，到终端粘贴执行即可」。
   - 安全说明 caption：「不会自动修改你的 ~/.claude 配置」。
   - 「查看完整接入指南」链接（P1：打开本地文档/内置说明页）。
4. **隐私选项** 卡片：开关「允许把任务摘要显示在壁纸上」+ caption「默认关闭。开启后仅在壁纸上显示你 Agent 报告的一行摘要，只保存在本机」。
5. **连接器详情** 折叠（默认收起）：Socket 路径、状态文件目录、权限（`0600`/`0700`）用 `type.mono` + 复制按钮；「打开连接器目录」。

### 3.6 隐私与数据页

1. **结论卡**（四行，图标 18px accent + 标题 13px medium + 说明 11.5px secondary；文案集中在 `PrivacyCopy`，与迭代 10 LLM 能力一致）：
   - `wifi.slash` 「默认不联网、不上传」— 无遥测、无崩溃上报；系统通知默认关闭，不主动连接任何服务，也不上传任何数据。
   - `key.fill` 「API Key 只存 macOS 钥匙串」— AI 对话默认关闭；开启后只请求你自己配置的 OpenAI 兼容端点，Key 不写入配置文件、日志或诊断信息。
   - `paperplane` 「只发白名单字段」— 开启 AI 对话后只发送人设、时间时段、状态活动、好感度等级、触发方式、话题分类；不发送 Agent 内容、文件路径、聊天记录。
   - `eye.slash` 「Agent 只记四样」— 状态、工具名、项目目录名、时间戳。
2. **数据位置卡**：
   - 应用数据 `~/Library/Application Support/Aijiang/` + [打开文件夹]
   - 连接器数据 `~/.aijiang/` + [打开文件夹]
   - 好感度存档 `affection.sqlite`（只读展示 + 说明「本地 SQLite，自动备份」）
   - 路径用 `type.mono` 11.5px secondary，按钮次要样式。
3. **完整说明** 折叠（7 条技术说明：默认不联网与系统通知默认关闭、AF_UNIX 0700/0600、Agent 最小采集、AI 对话默认关闭与 Key 只存钥匙串、只请求自配端点与白名单字段、不发送内容与日志不记 Key/对话正文、素材不下载不上传）。截图辅助 `--settings-expand-privacy` 可展开用于目检。

### 3.7 关于页

- 顶部：64px 圆角 16 应用图标（原创程序绘制：极光渐变 + 星点，不使用第三方素材），右侧名称「AI 酱壁纸引擎」22px semibold + 版本 `v0.1.0` 12.5px secondary + 一句话「把 AI 娘做成活的动态壁纸」。
- 信息卡：项目地址（Fangwenky/aijiang_wallpaper，可点击打开）、许可证「MIT（仅引擎代码）」、素材「内置角色与壁纸主题均为项目原创绘制；本地角色包由用户自备，不随应用分发」。
- 操作行：`重新查看引导`（次要按钮，P1 可接 P0 引导窗）、`检查更新`（P2，或 P0 先显示「通过 GitHub Releases 发布」文案）。

### 3.8 统一反馈组件

| 组件 | 规格 |
| --- | --- |
| **Toast** | 固定于窗口底部居中，距底 20px；pill 圆角 999，高 34，padding 0 14；bg `rgba(16,22,44,0.94)` + `shadow.toast`；图标 14px（成功 `checkmark.circle.fill` `success`）；文字 12.5px primary；进场 200ms（opacity 0→1 + y 6→0），停留 2.4s，出场 160ms；同屏最多 1 条，新替旧。 |
| **Banner（内联提示）** | 圆角 12，padding 12 14，bg `warn.bg`，描边 1px `warn.stroke`，图标 `exclamationmark.triangle.fill` `state.waiting`，标题 13px medium，正文 11.5px secondary，右侧可选文字按钮；用于连接器降级、配置损坏等。 |
| **空状态** | 卡片圆角 14，虚线描边，内边距 20，图标 24px tertiary，标题 13.5px medium，说明 11.5px secondary，主按钮 30px pill（accent 底）或次按钮。 |
| **加载** | <500ms 不展示；>500ms 卡片内显示 16px 旋转指示 + 「正在扫描角色包…」11.5px；骨架屏仅用于缩略图（1.2s 线性渐变呼吸，透明度 0.04→0.08）。 |
| **错误** | 表单内联错误：11.5px `danger` 色 + 图标，紧贴字段下方；破坏性操作确认沿用现有 `NSAlert` 文案与按钮（「重置,取消」），不改变 selftest 断言。 |

---

## 4. 首次启动引导 / 空状态

### 4.1 触发与存储

- 触发：`ui-state.json`（`~/Library/Application Support/Aijiang/ui-state.json`，目录 0700/文件 0600）不存在 `onboardingVersion` 或小于当前版本（`1`）时，在首次舞台启动完成后 600ms 弹出引导窗口（普通 level 0、居中、不置顶）。
- 完成/跳过：写入 `{"onboardingVersion":1,"completedAt":"..."}`；**不修改 `config.json` schema v3**。
- 重现：设置→关于「重新查看引导」、菜单栏「帮助 ▸ 重新查看引导」（P1）。
- 测试：应用内参数 `--onboarding-selftest` / `--show-onboarding` 钩子；测试使用临时 `--config-dir` 与临时 home，不碰真实用户状态。

### 4.2 引导窗口

窗口 880 × 560，圆角内容不靠系统标题栏（透明标题栏 + 全尺寸内容），左侧 360px 视觉区（当前步骤的壁纸主题 16:10 预览或角色剪影，圆角 20 + 阴影），右侧 440px 内容区（左对齐，左右 40px 内边距）；右上角 `跳过` 文字按钮（11.5px tertiary，hover 变 primary）；底部：步骤点（3 个 6px 圆点，当前为 accent 宽 18px 胶囊）+ 主按钮 34px pill（`开始` / `下一步：选主题` / `下一步：选角色` / `开始陪伴`）。

| 步骤 | 视觉区 | 内容区 | 操作 |
| --- | --- | --- | --- |
| 1 欢迎 | 极光星夜 + 原创角色「小酱」预览 | 标题 28px「欢迎来到你的新壁纸」；三条卖点（每个 18px accent 图标 + 13px 文字）：`好看的动态壁纸，整屏都是画面` / `角色会说话、会陪你、能养好感` / `连接本机 Agent，壁纸上就能看到她的工作状态` | 主按钮「开始」；次按钮「跳过引导」 |
| 2 选主题 | 随选择实时切换预览 | 标题 22px「挑一张你喜欢的壁纸」；两张主题卡横排（同设置页主题卡，缩略图 1:0.625 + 名称 + 一句话）；默认选中当前主题 | 主按钮「下一步：选角色」；次按钮「上一步」 |
| 3 选角色 | 当前选中角色预览 | 标题 22px「让她成为你的桌面伙伴」；角色卡网格（横排 4 个可滚动，同设置页角色卡，92×116）；若本地无包则显示一行引导：「现在先用内置的原创角色『小酱』；想换成你喜欢的 AI 娘，点『打开角色文件夹』把角色包放进去再回来。」+ 按钮 `打开角色文件夹` / `重新扫描`；不显示第三方示例图 | 主按钮「开始陪伴」；次按钮「上一步」 |
| 4 完成（可选 3→完成合并） | 壁纸全屏示意图 | 标题 22px「已经就位」；快捷键卡三行：菜单栏「✦」图标打开菜单 / `⌥⌘D` 随时停用并恢复原本壁纸 / `⌥⌘P` 暂停动画；一句「想安静工作时按 ⌥⌘D 就能回到原壁纸」。 | 主按钮「知道了」→ 关闭并写 `ui-state.json` |

> 简化取舍：P0 实现 **3 步**（欢迎 → 主题 → 角色）并用完成态覆盖式卡片展示快捷键（第 3 步主按钮后在同一窗口内切换为完成页），减少一步点击；不引入任何第三方素材，视觉区直接用现有 `WallpaperPreviewView` 渲染实时主题 + 当前角色。

### 4.3 引导动效

- 步骤切换：内容区旧内容 120ms 淡出，新内容 240ms 淡入 + 右移 16px（方向：下一步从左入、上一步从右入）；步骤点宽度 180ms 过渡。
- 主题/角色卡选中：同设置页（180ms）。
- 窗口出现：150ms opacity 0→1（macOS 默认 `makeKeyAndOrderFront` 即可，不额外做缩放）。
- Reduce Motion：无位移，仅 opacity。

---

## 5. 菜单栏与快捷键

### 5.1 状态栏图标

- 默认：SF Symbol `sparkles`（模板图，随菜单栏明暗自动适配），tooltip「AI 酱壁纸引擎」。
- 状态叠加（P1）：Agent 活跃时在图标右下叠加 4px 状态点（用 `NSImage` 合成模板点位图），颜色不可着色于模板图时改用不同 symbol：`sparkles`（待机）/ `sparkle`（Agent 活跃）/ `sparkles` 加斜线（已停用，`sparkles.slash` 若系统无此符号则用 `moon.zzz` 仅工具提示变化）。**P0 先做菜单内摘要，图标变化列为 P1。**
- 点击行为：保持现有弹出菜单（不改为左键设置/右键菜单——避免改变已有习惯与测试假设）。

### 5.2 菜单结构（P0）

```text
┌──────────────────────────────────────────────┐
│  AI 酱壁纸 · 正在运行                        │  ← 禁用项，13px 加粗（运行中/已暂停/已停用）
│  极光星夜 · 小酱 · 好感度 Lv.3              │  ← 禁用项，11.5px 次级色
├──────────────────────────────────────────────┤
│  设置…                             ⌘,       │
├──────────────────────────────────────────────┤
│  ✓ 暂停动画                          ⌥⌘P     │  ← 暂停时显示勾；文案「继续动画」
│  ✓ 停用壁纸（恢复原壁纸）             ⌥⌘D     │  ← 停用时显示勾；停用后舞台销毁
├──────────────────────────────────────────────┤
│  壁纸主题 ▸                                  │  → ✓ 极光星夜 /   樱色晨曦
│  角色 ▸                                      │  → [内置] ✓ 小酱 / 小酱视频演示
│                                              │     ─────────────
│                                              │     [本地]   小克 / 千问 / 白龙 …
│  好感度 ▸                                    │  → Lv.3 · 120/180 XP
│                                              │     互动 12 次 · 陪伴 84 分钟
│                                              │     ─────────────
│                                              │     重置好感度…
├──────────────────────────────────────────────┤
│  退出 AI 酱                         ⌘Q       │
└──────────────────────────────────────────────┘
```

- 顶部两个禁用项构成「状态摘要」，不显示版本号（版本在设置→关于/侧栏底部）。
- 「壁纸主题」「角色」上移到暂停/停用之前或之后？**放在停用之后、好感度之前**（保持「系统级操作 → 外观选择 → 养成 → 退出」的语义分组）；常用度上主题/角色是高频，因此从原来的「停用之后隔一根分割线」改为紧随其后的独立分组，去掉多余分割线。
- 停用项文案统一为「停用壁纸（恢复原壁纸）」/ 已停用时为「启用壁纸」并带勾；暂停为「暂停动画」/「继续动画」并带勾。保留既有 action selector 名称，避免 selftest 依赖失效；selftest 检查 `settingsItem.keyEquivalent == ","` 与 modifier 仍满足。
- 角色子菜单：内置组与本地组之间用分隔线（保留现有 `lastSource != pack.source` 逻辑）；当前项勾选；本地组为空时不显示空组（P0 可在子菜单末尾加「打开角色文件夹…」P1）。
- 菜单宽度自适应；本地角色名最长截断 40 字符（P1）。

### 5.3 快捷键

| 快捷键 | 功能 | 现状 | P0 调整 |
| --- | --- | --- | --- |
| `⌥⌘D` | 停用/启用壁纸（停用即销毁窗口恢复原壁纸） | 已实现（Carbon 全局热键） | 保留；菜单项文案与勾选同步 |
| `⌥⌘P` | 暂停/继续动画 | 已实现 | 保留；菜单项文案与勾选同步 |
| `⌘,` | 打开设置（仅应用为前台时生效，accessory 应用主要经菜单栏） | 菜单项已绑定 | 保留（全局设置热键 P1 可选，不默认注册以避冲突） |
| `⌘Q` | 退出 | 菜单项已有 | 保留 |
| 引导完成页 | 展示上述三个快捷键 | 无 | 新增展示 |

---

## 6. 壁纸上的气泡、Agent 状态 HUD 与好感度提示

> 全部实现于现有桌面层窗口的 WKWebView 渲染层（`packages/renderer/src/`），`pointer-events:none`，不进入命中掩码，不新增窗口，不参与原生焦点；由宿主通过既有 `pushState` 消息补充 `themeAccent` 字段（字符串 `#RRGGBB`），CSS 变量 `--accent` 同步。

### 6.1 气泡（升级版）

| 属性 | 普通气泡（说话） | Agent 小额气泡（保留，弱化） |
| --- | --- | --- |
| 最大宽度 | 300px | 260px |
| 内边距 | 10px 14px 11px | 7px 12px 8px |
| 圆角 | 16px | 14px |
| 字体 | 500 14px/1.5 `-apple-system, "PingFang SC"` | 500 13px/1.4 |
| 文字色 | `#F4F7FF` | `#E8EEFF` |
| 背景 | `rgba(12,17,36,0.86)` + `backdrop-filter: blur(18px) saturate(1.35)` | `rgba(14,20,42,0.84)` + blur 14px |
| 描边 | `1px solid rgba(255,255,255,0.16)` | `1px solid color-mix(in srgb, var(--accent) 45%, transparent)` |
| 阴影 | `0 10px 28px rgba(0,0,0,0.38)` | `0 6px 18px rgba(0,0,0,0.32)` |
| 尾巴 | 10×10 旋转 45°，同背景/描边（用 `clip-path` 或双层伪元素避免 blur 断口） | 8×8 |
| 点缀 | 文本左侧 6px 圆点 `var(--accent)`（仅普通气泡；Agent 气泡用状态色） | 状态色圆点 |
| 定位 | 角色包围盒顶部上方 12px，水平居中并夹在 `[16, vw-16]` | 同上，偏移 8px |
| 进场 | 180ms：`opacity 0→1`，`translate(-50%, calc(-100% - 6px)) scale(0.96)` → `translate(-50%, calc(-100% - 12px)) scale(1)` | 同 |
| 出场 | 140ms 反向 | 同 |
| 最大时长 | 默认 4000ms（可设 2–8s） | 1.6–3.2s（现状保留） |

- 降级：若 `backdrop-filter` 导致性能超预算（复测 CPU 均值 > 8%），改为 `rgba(12,17,36,0.92)` 纯色，其余不变。
- 气泡文本：保持现有台词包加载逻辑；普通气泡支持两行折行，超过 3 行省略号（`-webkit-line-clamp: 3`）。
- 点击爱心：改用当前主题 `accent` 色（极光青 / 樱粉），尺寸 20px，700ms 上浮 48px 淡出；一次点击最多生成 3 个（间隔 80ms），全部用 `transform/opacity`。

### 6.2 Agent 状态 HUD（新增，核心差异点）

**形态**：屏幕右上角、贴近内容区安全边距（top 16px、right 20px；避让菜单栏——窗口内容坐标从菜单栏下方开始，若全屏窗口包含菜单栏则 top 36px）的一枚**状态胶囊**。

```text
┌────────────────────────────────────────┐
│  ●  思考中 · Claude Code               │   ● 6px/8px 状态点（带脉冲）
└────────────────────────────────────────┘   文案 12.5px 500；次要信息 12px 75% 透明
```

| 属性 | 规格 |
| --- | --- |
| 尺寸 | 高 30px，自动宽（最大 320px），padding 0 12px，图标-文字间距 8px |
| 圆角 | 999px（胶囊） |
| 背景 | `rgba(10,15,34,0.78)` + `backdrop-filter: blur(20px) saturate(1.3)`（降级为 `rgba(10,15,34,0.9)`） |
| 描边 | `1px solid rgba(255,255,255,0.14)`；waiting_approval 时 `1px solid rgba(255,198,109,0.55)` |
| 阴影 | `0 8px 24px rgba(0,0,0,0.35)` |
| 状态点 | 8px 圆点，颜色见 §2.1；thinking / waiting_approval 时 1.6s / 1.2s opacity+scale 脉冲，其它状态静止 |
| 文案映射 | thinking →「思考中」/ running_tool →「执行工具」/ waiting_approval →「等你确认」/ done →「完成了」/ error →「出错了」；若有 `label`（工具名等）附在状态后「· Bash」；多会话时尾部「· 2 个会话」 |
| 来源标注 | 右侧次级文字（12px，`rgba(244,247,255,0.7)`）：`Claude Code` / `Codex` 等 source；仅单来源时显示 |
| 显示策略 | 仅当聚合状态 `isActive`（thinking/running_tool/waiting_approval）显示；`done` 显示 2.4s 后自动收起；`error` 显示 5s 后收起；`idle` 隐藏；隐藏时 `display:none`（不产生任何动画/合成开销） |
| 进场/出场 | 200ms 淡入 + `translateY(-4px→0)`；180ms 淡出 |
| 状态切换 | 颜色 160ms 过渡；文案直接替换（不抖动宽度，用 min-width 80px 减少跳动） |
| 交互 | 无（`pointer-events:none`），不进入命中掩码，不遮挡桌面图标命中（位于 DOM 层但穿透） |
| 多状态优先级 | waiting_approval > error > running_tool > thinking > done（与现有聚合逻辑一致） |
| 无障碍 | `role="status" aria-live="polite"`，仅在状态变化时更新文本 |

**与气泡的关系**：HUD 负责「持续可见的状态」，Agent 小额气泡负责「事件瞬间的一句话」（如「跑起 Bash 来了」「改完了」）。两者同时出现时，小额气泡仍贴着角色头顶，HUD 固定在右上角，不重叠（角色在右下，气泡在角色头顶，垂直位置通常低于 HUD）。同一次状态切换：先 HUD 更新（0ms），小额气泡延迟 120ms 出现，避免视觉同时跳动。

### 6.3 好感度反馈

1. **点击涨好感**：爱心旁冒出轻量浮字「+2」12px accent，向上浮 24px / 600ms / 淡出，位置在点击点右上 8px；与爱心共用一次动画触发（不额外增加 DOM 常驻）。
2. **升级卡**（复用气泡锚点位置、位于角色头顶上方 16px；替换当前台词气泡的位置，升级台词气泡延迟 1.2s 再出）：
   ```text
   ┌────────────────────────────────┐
   │  ♥ 好感度 Lv.3                 │   标题 13px semibold；心形 12px accent
   │  ▓▓▓▓▓▓▓▓▓░░░░░░  12 / 60 XP    │   进度条 4px 高，圆角 999，填充 accent 渐变；数字 11.5px
   └────────────────────────────────┘
   ```
   - 背景 `rgba(12,17,36,0.88)` + blur 18px，描边 `1px solid var(--accent.glow)`，阴影同气泡；padding 10px 14px；圆角 14px。
   - 进场 240ms（scale 0.96→1 + 上浮 6px），停留 2.8s，出场 200ms；Reduce Motion 只淡入淡出。
3. **设置/菜单展示**：见 §3.4 与 §5.2（菜单栏好感度摘要保留现有文案「好感度 Lv.N · x/need XP」）。

### 6.4 壁纸层性能保护

- 新增 DOM 仅 2 个节点容器（`.hud-layer`、升级卡复用 `.bubble-layer` 内元素）；隐藏时 `display:none`。
- 所有动画只改 `transform`/`opacity`，不触发布局；`will-change` 只在显示期间添加，隐藏时移除。
- HUD 脉冲与气泡 blur 只在小面积元素上；全屏无任何新增 CSS 滤镜。
- 待机（无 Agent、无气泡）时新增元素全部隐藏，DOM 变更数为 0，预期 CPU 与迭代 5 持平（6.6–7.5%）；实现后必须在虚拟显示器复测 60s 待机均值 ≤8%、RSS ≤300 MB，并检查 WindowServer 不增加明显合成开销。

---

## 7. 壁纸主题切换体验

- **入口一致性**：设置→外观（主题卡）、引导第 2 步（主题卡）、菜单栏「壁纸主题 ▸」（带勾）。三处都显示同样的主题名称与顺序（极光星夜在前，默认）。
- **主题卡信息**：名称 + 一句话气质（沿用 `WallpaperTheme.summary`，可精简：「深蓝夜空 · 流动极光 · 星群与流星」/「暖色晨霞 · 云海 · 飘落花瓣」）+ 16:10 渐进缩略图。
- **切换动效**：
  - 设置内预览：收到主题变更后 300ms opacity 交叉淡入（旧主题淡出 / 新主题淡入，可在 `WallpaperPreviewView` 中用两个 `WallpaperBackgroundView` 叠加或 CA transition）。
  - 壁纸窗口背景：`WallpaperBackgroundView` 替换时加 300ms `CABasicAnimation` opacity 0→1（保持旧背景到新背景就绪再移除，避免闪黑）；不改变窗口层级/不透明属性。
  - 强调色联动：宿主在切换主题后向渲染层推送 `{type:"state", themeAccent:"#RRGGBB"}`；渲染层设置 `:root { --accent: ...; --accent-soft: ...; }`，气泡描边、HUD 描边/点色、爱心 200ms 过渡。
  - Toast：「已切换壁纸主题：极光星夜」。
- **菜单栏切换**：点击后菜单关闭，壁纸与设置预览同步过渡；若有设置窗口打开，仅刷新主题卡选中态与预览。
- **持久化**：沿用 `config.json` 的 `wallpaperTheme`（schema v3 不变）。

---

## 8. 加载 / 空态 / 错误 统一风格

| 场景 | 组件 | 文案（人话） |
| --- | --- | --- |
| 首次扫描角色包 | 无（<500ms 静默） | — |
| 扫描较慢 | 卡片内 spinner | 「正在扫描角色包…」 |
| 本地无角色包 | 空状态卡（虚线） | 「还没有添加本地角色包」+「把角色包文件夹放进角色目录后点重新扫描」+ [打开角色文件夹] [重新扫描] 链接「查看角色包格式」 |
| 角色包被拒绝 | 折叠 Disclosure | 「1 个角色包未加载（查看原因）」→ 列表：目录名 + 中文原因 |
| 连接器 socket 失败 | 黄色 Banner | 「本机通道未启动，已自动改用备用方式，不影响使用」+ 折叠「技术详情」 |
| 连接器未收到事件 | 状态卡 | 「已就绪 · 等待 Agent 任务」+「连接着本机 Agent 工具，有任务时壁纸上会出现状态提示」 |
| 台词覆盖无效 | 内联错误 | 「这个文件不是有效的台词包（缺少 lines 字段）」 |
| 气泡数值非法 | 内联错误 | 「最小间隔不能大于最大间隔」 |
| 配置加载失败 | 顶部 Banner | 「配置文件无法读取，已使用默认设置（原文件已保留）」 |
| 重置好感度 | 现有 NSAlert | 「重置好感度？」按钮「重置 / 取消」（不变） |
| 保存成功 | Toast | 「已保存」「已换成 小克」「已切换壁纸主题：樱色晨曦」 |

---

## 9. 可选的声音与动效点缀原则

- **P0 不做声音**。P2 如需提供：
  - 仅使用**程序合成音**（`AVAudioEngine` + 简单正弦/三角波包络现场生成，或仓库内自绘脚本生成的原创 wav），**不引入任何第三方音频素材**。
  - 默认**关闭**；在「陪伴」页提供总开关与音量（0–100%，默认 30%）。
  - 只给 3 个瞬间：点击角色（柔和「ding」，约 80ms，音量低）、升级（三音上行，约 400ms）、Agent 完成（极轻「pop」，约 60ms）；Agent 出错不发声，避免打扰。
  - 系统静音/勿扰/专注模式下不播放；锁屏/空闲时不播放；通过系统音量与「降低提示音」选项尊重用户设置。
- **动效点缀**：只在「状态改变 / 用户操作」时出现（气泡、HUD、升级、爱心、主题切换）；**不做常驻装饰动画**（例如不额外加背景粒子、UI 呼吸光），避免抢注意力与增加功耗。
- 所有动效遵守 §2.4 的 Reduce Motion 规则。

---

## 10. 技术选型建议

### 10.1 设置窗口：推荐 SwiftUI 内嵌现有 NSWindow（P0 采用）

**方案 A（推荐，P0）**：沿用现有 `SettingsWindowController` 的 `NSWindow`（普通 level 0、可关闭/可缩放、`hidesOnDeactivate = false`），把内容替换为 `NSHostingController(rootView: SettingsRootView(model:))`，`window.contentViewController = hosting`。
- **优点**：无需新进程/WebView（不增加内存与安全面，不触发 CSP/桥接审查）；原生玻璃材质、开关、滑杆、分段控件与 macOS 观感一致；布局代码可读、迭代快；SwiftUI `@StateObject` 与现有 `StageController` 通过薄协议桥接。
- **结构**：
  - `SettingsViewModel: ObservableObject`：持有可展示状态（packs、activePack、themeID、themes、affection、connectorStatus、bubbleConfig、rejectedPacks）与动作（`selectTheme`、`selectCharacter`、`rescanCharacters`、`openCharactersFolder`、`setBubblePreset`、`setBubbleDuration`、`chooseDialogue`、`resetAffection`、`copyClaudeCommand`、`setSummary`、`openDataDir` 等），内部调用 `StageController` 现有方法（`updateWallpaperTheme`、`updateUserConfig`、`confirmAndResetAffection` 等）。`updateUserConfig` 触发舞台重建的既有行为不变。
  - `SettingsActions` 协议：把上述动作抽成协议，selftest 可直接调用 ViewModel 动作并检查状态，不依赖具体控件类型，也不注入 OS 输入。
  - Windows 预览：`NSViewRepresentable` 包装现有 `WallpaperPreviewView`；页面不可见/窗口关闭时调用 `stop()`。
  - 缩略图：`CharacterThumbnailLoader`（actor 或串行队列 + `NSCache<NSString, NSImage>`）用 ImageIO `kCGImageSourceThumbnailMaxPixelSize = 192` 解码，优先读 `cache/characters/<id>/` 的预缩放缓存，不整张解码 4096 大图；失败用渐变占位。
  - 被拒绝包：`StageController` 现在只写日志；新增内存列表 `rejectedLocalPacks: [(dir, reason)]`（由 `CharacterPackValidator` 扫描时返回），设置页显示中文映射。**不改变磁盘格式**。
  - `ui-state.json`：`UIStateStore` 读写（0600/0700，原子写），仅含 `onboardingVersion`、`completedAt` 等 UI 偏好；不触碰 `config.json` schema v3。
  - 版本号：统一从 `StageInfo.version` 读取，修复关于页文案过期。
- **需要保留的测试兼容**：
  - `--settings-selftest` 现有断言（主题切换/恢复、角色切换/恢复、气泡开关与恢复、summary、台词覆盖、复制指引、重置确认弹窗、菜单「设置… ⌘,」）改为通过 ViewModel 动作 + 状态断言验证；确认弹窗仍经 `resetConfirmOverride` 检查（不弹真实模态框）。
  - 新增 `--settings-selftest-redesign`：校验侧栏 5 页可切换、主题卡选中同步、角色卡选择持久化、空态检测（临时空目录）、被拒绝包列表展示。
  - 补充单测：`SettingsViewModelTests`（预设到配置值映射、校验错误文案、缩略图缓存命中、ui-state 迁移/写入权限）。
- **回退**：若个别控件（如流式玻璃背景 + 全尺寸内容）在最低 macOS 13 上表现异常，可局部用 `NSViewRepresentable`（`NSVisualEffectView`）替代，不整体回退到 AppKit 表单。

**方案 B（不推荐，v1.0 再评估）**：WKWebView + React 设置页。需新增 WebContent 进程（内存增加）、CSP/桥接白名单重新审查、与壁纸 WebView 的双 WebView 协调、主题与资源打包复杂度；ADR-0005 已记录此取舍。当前设置项数量与体量用 SwiftUI 完全可覆盖，因此 P0 不采用。

**方案 C（不推荐）**：纯 AppKit 手工美化现有 `NSStackView`。成本不低于 SwiftUI（要自绘卡片/选中态/材质），后续扩展差；仅在 SwiftUI 桥接出现不可解问题时作为退路。

### 10.2 首次引导：SwiftUI 普通窗口

- 新建 `OnboardingWindowController`（`NSWindow` level .normal，880×560，可关闭不可缩放，按屏幕居中，`isReleasedWhenClosed = false`），内容为 `OnboardingView`（SwiftUI）。
- 预览区复用 `WallpaperPreviewView`（NSViewRepresentable），只渲染当前所选主题 + 角色。
- 完成后回调 `StageController` 写 `ui-state.json`；跳过同样写入。引导不阻塞壁纸启动（壁纸先显示，引导 600ms 后出现）。
- 测试钩子：`--show-onboarding`、`--onboarding-selftest`（在临时 home 下验证首次出现→完成→不再出现；主题/角色选择写入 `config.json` 的既有字段）。

### 10.3 壁纸气泡 / HUD：渲染层增量改造

- 文件：`packages/renderer/src/styles.css`（替换 `.speech-bubble` 样式、新增 `.agent-hud` / `.hud-layer` / `.levelup-card` 与 CSS 变量）、`packages/renderer/src/bubble/ui.ts`（气泡点缀/尾巴、可选），新增 `packages/renderer/src/agent/hud.ts`（HUD 状态→文案/颜色类名映射、显示/隐藏计时、`aria-live`）。
- 宿主：`StageView.pushState` 增加 `themeAccent` 字段（由 `WallpaperTheme.accent` 转换 hex）；`currentStateDict()` 已有 `agentState/agentLabel/agentActiveCount/agentSeq/agentSummary` 可直接复用；HUD 文案映射放在渲染层，避免宿主与渲染层双份文案。
- 兼容：旧版 `agent` 气泡保留为事件瞬间提示；`--wallpaper-selftest` 与命中掩码测试不变（HUD 不参与命中）；渲染层单测新增：状态→文案/颜色映射、HUD 隐藏规则（idle 不显示、done 2.4s 自动隐藏、error 5s）、多会话文案。
- 性能回归：实现后跑 60s 待机 + Agent 活跃 30s 两种场景性能采样（虚拟显示器）；若 `backdrop-filter` 超预算则按 §6.1 降级纯色。

### 10.4 菜单栏 / 主题切换

- `StageController.setupMenuBar` / `updateMenu`：重排菜单项、增加顶部两行状态摘要（`NSMenuItem` disabled，设置 attributedTitle 实现 secondary 色）、动态文案与勾选（`state = .on/.off`）；保留现有 selectors 与 `settingsItem` 属性名；selftest 增加菜单结构断言（摘要文案随 disabled/paused/theme/character 变化）。
- 主题切换过渡：在 `WallpaperBackgroundView`（或 `StageView` 的窗口层）替换背景时使用 300ms `CABasicAnimation` opacity；确保电池/锁屏冻结状态下直接切换不启动动画（speed 0）。
- `WallpaperPreviewView`：增加 `setTheme(_:) crossfade` 或双层背景；提供 `isVisible` 控制预览动画启停。

### 10.5 改动范围与文件地图（供实现参考）

| 模块 | 主要文件 | 改动 |
| --- | --- | --- |
| 设置 UI | `apps/desktop/Sources/AijiangStage/SettingsWindowController.swift` → 可拆为 `Settings/SettingsWindowController.swift`、`SettingsViewModel.swift`、`SettingsRootView.swift` 及 5 个页面 View | 重做 |
| 引导 | 新增 `Onboarding/OnboardingWindowController.swift`、`OnboardingView.swift`、`UIStateStore.swift` | 新增 |
| 主题切换过渡 | `WallpaperBackgroundView.swift`、`WallpaperPreviewView.swift`、`StageView.swift` | 小改 |
| 菜单栏 | `StageController.swift`（`setupMenuBar`、`updateMenu`、`selectWallpaperTheme`、`selectCharacter`） | 中改 |
| 壁纸气泡/HUD | `packages/renderer/src/styles.css`、`bubble/ui.ts`、新增 `agent/hud.ts`、`main.ts`（接线） | 中改 |
| 测试 | `SettingsWindowController.swift` 内 selftest、`Tests/AijiangStageTests/` 新增单测、`packages/renderer/test/` 新增 HUD 测试 | 扩展 |
| 文档 | `docs/research/` 新增迭代报告、必要时新增 ADR-0008（设置界面 SwiftUI 化） | 新增 |

---

## 11. 改动验收清单（实现后逐项核对）

**视觉与规范**
- [ ] 所有界面使用 §2 token（颜色/字号/圆角/间距/动效）；深色模式下无默认灰表单残留；强调色随主题切换（极光青/樱粉）。
- [ ] 设置窗口 920×620（最小 820×560），普通 level 0，不置顶，`--settings-selftest` 窗口属性断言保持通过。
- [ ] 外观页：16:10 实时预览、主题卡片 2 张（渐变缩略图 + 选中环 + 勾选）、角色卡片网格（缩略图 + 内置/本地徽标 + 选中态）、空态卡、被拒绝包折叠、高级折叠。
- [ ] 陪伴页：气泡分段预设 + 显示时长滑杆 + 自定义折叠 + 内联校验；台词来源与恢复默认；好感度等级环/进度条/统计/重置。
- [ ] Agent 页：状态卡（就绪/活跃/降级 Banner）、5 状态图例、三步接入卡与命令复制、摘要开关、详情折叠。
- [ ] 隐私页：三句结论卡 + 数据位置 + 打开文件夹 + 完整说明折叠。
- [ ] 关于页：版本号来自 `StageInfo.version`（不再是「迭代 4」）。
- [ ] Toast 固定在窗口底部、修改即时生效可见；同屏一条。

**引导与菜单**
- [ ] 首次启动出现 3 步引导（可跳过）；完成后写 `ui-state.json`（0600）；二次启动不出现；「重新查看引导」可再次打开。
- [ ] 无本地角色包时引导第 3 步与设置外观页均显示空态引导；「打开角色文件夹」「重新扫描」可用。
- [ ] 菜单栏顶部两行状态摘要、勾选与动态文案正确（运行中/已暂停/已停用、主题、角色、好感度）；`⌘,` 仍打开设置。

**壁纸层**
- [ ] 气泡为深色玻璃（blur/描边/accent 点缀），两套主题下对比度足够；Agent 小额气泡保留并弱化。
- [ ] HUD 仅在 Agent 活跃时显示；5 状态颜色/文案正确；waiting_approval 闪烁提醒；done 2.4s、error 5s 自动隐藏；无 Agent 时 `display:none`。
- [ ] 气泡、HUD、升级卡、爱心全部 `pointer-events:none`，命中掩码与点击行为不变；不新增窗口/层级。
- [ ] 主题切换 300ms 交叉淡入，预览与壁纸同步，强调色联动。

**约束与测试**
- [ ] 待机 60s 性能复测：CPU 均值 ≤8%，RSS ≤300 MB，fps ~30；空闲/遮挡/锁屏/电池降载行为不退化。
- [ ] 停用/退出/`kill -9` 后窗口销毁，整屏与基线逐像素一致（原壁纸保障）。
- [ ] `swift test`、`pnpm --dir packages/renderer typecheck`、`pnpm --dir packages/renderer test`、`--settings-selftest`、`--wallpaper-selftest` 全绿。
- [ ] 全程未移动真实鼠标、未注入系统级键鼠事件、未在主屏弹窗；截图在虚拟显示器完成。
- [ ] 仓库无第三方图片/字体/音频；`config.json` schema v3 兼容（旧配置加载/迁移不变）；`ui-state.json` 新增且权限 0600。

---

## 12. 取舍与风险

| 取舍 | 决定 | 理由 |
| --- | --- | --- |
| 设置页 SwiftUI vs WKWebView | P0 用 SwiftUI 内嵌现有 NSWindow | 不新增进程/安全面、内存更低、迭代快；满足全部设计目标 |
| 深色优先 vs 跟随系统浅色 | P0 固定深色（`.darkAqua` 外观） | 与两套壁纸（尤其夜主题）气质统一；浅色适配列 P2 |
| 气泡玻璃 blur vs 纯色 | 先玻璃，复测超预算则降级纯色 | 兼顾质感与硬性性能预算，降级路径明确 |
| HUD 常驻 vs 仅活跃 | 仅 Agent 活跃/短暂完成/出错时显示，待机隐藏 | 不打扰、不增加待机合成开销；状态「持续可见」只在需要时 |
| 引导是否自动弹出 | 只在首次启动（或重看时）出现，可跳过 | 不打扰老用户；不改变舞台启动顺序 |
| 空态/示例角色 | 只用项目原创形象，不随仓库分发第三方示例 | 合规红线；引导文案引导用户放入自己的角色包 |
| 菜单快捷键双通道 | 保留 Carbon 全局热键 + 菜单显示相同组合 | 不改变现有行为与测试；菜单可发现性提升 |
| 引导/设置新增依赖 | 零第三方依赖（SwiftUI + 系统符号 + 现有代码） | 不增加供应链风险与体积 |

**主要风险与缓解**
1. **SwiftUI 与现有 selftest/actions 耦合**：先把 `StageController` 的界面动作抽成 ViewModel 协议，selftest 改为动作驱动，再替换 UI，避免测试大面积重写。
2. **大图角色缩略图解码开销**：必须走 192px 缩略解码或缓存目录，禁止整图解码进内存；加载异步 + NSCache。
3. **壁纸层新增 blur/脉冲超预算**：按 §6.1/§6.4 降级，且复测脚本纳入交付。
4. **主题切换交叉淡入在冻结态（电池/锁屏）异常**：冻结态下直接替换，不启动动画；测试覆盖 `--simulate-battery` + 切换。
5. **配置兼容**：不改 `config.json` 字段与校验；预设值映射到现有 `bubble.minIntervalSec/maxIntervalSec/cooldownSec`，UI 状态独立文件。
