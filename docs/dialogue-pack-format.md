# AI 酱台词包格式 v1（Aijiang Dialogue Pack）

台词包是一个 JSON 文件，定义角色气泡的台词与说话节奏。支持三种来源，按优先级从高到低：

1. **独立覆盖文件**：`--dialogue <path>` 或 `~/Library/Application Support/Aijiang/dialogue.json`（后者文件权限建议 0600，目录由应用收紧为 0700）；
2. **角色包内台词包**：`character.json` 的 `"dialogue": "dialogue.json"`（相对包内路径，仅允许 `.json`）；
3. **内置中文台词**（`packages/renderer/src/bubble/dialogue.ts`，项目原创文案）。

严格校验器：`packages/renderer/src/bubble/dialogue.ts`（`validateDialoguePack`）。校验失败时记录日志并回退下一级，不使舞台崩溃。

> 安全说明：渲染页 CSP 为 `connect-src 'none'`，Web 层不会 `fetch` 台词文件；宿主在启动时读取台词 JSON 并作为 boot config 注入（见 ADR-0004）。

## 文件结构

```json
{
  "format": "aijiang-dialogue",
  "version": 1,
  "options": {
    "enabled": true,
    "minIntervalSec": 28,
    "maxIntervalSec": 70,
    "cooldownSec": 6,
    "durationMs": 4200,
    "clickCooldownSec": 1.5
  },
  "lines": {
    "standby": ["今天也要元气满满呀～"],
    "night": ["夜深了，早点休息吧。"],
    "idle": ["你离开一会儿啦？我先在这儿等你。"],
    "battery": ["电量不多啦，记得插上电源。"],
    "click": ["嗯？我在呢！"],
    "levelup": ["好感度升级到 Lv.{level} 啦，谢谢你！"]
  }
}
```

## 字段

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `format` | 是 | 固定 `"aijiang-dialogue"` |
| `version` | 是 | 固定 `1` |
| `lines` | 是 | 台词分类对象，至少 1 个分类；每个分类 1–60 条，每条非空字符串 ≤160 字符 |
| `options` | 否 | 默认说话节奏（可被宿主 `config.json` 的 `bubble` 或 CLI 覆盖，见下） |
| `lines.standby` | 否 | 日常待机台词 |
| `lines.night` | 否 | 夜间（本地时间 22:00–05:59）优先台词 |
| `lines.idle` | 否 | 进入空闲状态时说一次（`--idle-sec` 触发） |
| `lines.battery` | 否 | 电池供电 / 低电量策略时使用 |
| `lines.click` | 否 | 点击角色互动台词 |
| `lines.levelup` | 否 | 好感度升级台词，支持 `{level}` 占位符（替换为新等级） |

未知分类会被拒绝；缺失的分类按回退链取词：`standby → night → click`、`night → standby → click`、`idle → standby → click`、`battery → standby → click`、`click → standby`、`levelup → click → standby`。

## 说话节奏（options）

| 字段 | 默认 | 允许范围 | 含义 |
| --- | --- | --- | --- |
| `enabled` | `true` | 布尔 | 是否启用气泡（`--no-bubble` 可强制关闭） |
| `minIntervalSec` | `28` | 1–3600 | 偶尔说话的最小间隔（秒） |
| `maxIntervalSec` | `70` | 1–7200 | 偶尔说话的最大间隔（秒），小于 min 时按 min 处理 |
| `cooldownSec` | `6` | 0–3600 | 全局冷却：任意一次开口后的最小间隔 |
| `durationMs` | `4200` | 800–20000 | 单条气泡显示时长（毫秒） |
| `clickCooldownSec` | `1.5` | 0–60 | 点击台词独立冷却 |

优先级：**内置默认 < 台词包 `options` < 宿主 `~/Library/Application Support/Aijiang/config.json` 的 `bubble` 字段 < CLI 参数**。

`config.json` 中 `bubble` 可写同名字段：

```json
{
  "bubble": {
    "enabled": true,
    "minIntervalSec": 35,
    "maxIntervalSec": 90,
    "cooldownSec": 8,
    "durationMs": 5000,
    "clickCooldownSec": 2.0
  }
}
```

对应 CLI：`--bubble-min`、`--bubble-max`、`--bubble-cooldown`、`--bubble-duration`、`--bubble-click-cooldown`、`--no-bubble`。

## 行为约定

- **偶尔说话**：只在角色处于可见、有帧循环的 `standby` 或 `battery` 状态时调度；`idle` / 遮挡 / 锁屏 / 暂停 / 停用时不主动开口，恢复后重新安排下一次间隔（避免解锁瞬间刷台词）。
- **状态选词**：夜间（22:00–05:59）优先 `night`，否则按 `idle` / `battery` / `standby` 选择分类。
- **点击**：点角色出 `click` 台词，受 `clickCooldownSec` 与全局冷却约束，并重置下一次偶尔说话时间。
- **进入空闲**：切到空闲状态时说一次 `idle` 台词（同样受全局冷却约束）。
- **升级**：宿主发来 `level-up` 事件时出 `levelup` 台词，无视冷却并替换 `{level}`。
- **不重复**：同一分类连续两次尽量不选同一条（多于 1 条时顺延一条）。
- **呈现**：气泡是同一桌面层窗口内 WKWebView 的绝对定位 DOM（`.bubble-layer` / `.speech-bubble`，`pointer-events: none`），不新建窗口、不参与原生命中掩码、不抢焦点。
