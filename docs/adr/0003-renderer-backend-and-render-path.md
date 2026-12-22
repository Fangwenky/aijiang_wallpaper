# ADR-0003：舞台渲染后端与渲染路径（v0.1 迭代 1）

> 状态：Accepted（2026-12-22，基于 v0.1 迭代 1 实测）
> 相关：ADR-0001（窗口策略）、ADR-0002（外壳选型）、[v0.1 迭代 1 报告](../research/v0.1-iter1-stage.md)、[WKWebView 渲染 spike](../research/wkwebview-render-spike.md)

## 背景

- ADR-0002 已确定外壳为「原生 Swift 舞台进程（AppKit 桌面层透明窗口）+ WKWebView 渲染」。
- WKWebView 渲染 spike 实测：PixiJS WebGL 呈现链路 CPU 约 11–13%（裸最小页 11.19%），超过 PLAN 2.2 的「待机 CPU 平均 ≤ 8%」硬预算；spike 明确要求 v0.1 带真实角色运行时优化并复测，不得默认放宽预算。
- 迭代 1 需要落地分层 PNG 参数动画（呼吸/眨眼/摇摆/点击反馈）、命中测试与桌面层窗口，并给出可复现的实测数据。
- 约束：CSP 不允许 `unsafe-eval`；WKWebView 下 `file://` 页面的 canvas `getImageData` 与 WebGL `texImage2D` 会被安全策略拦截；主屏 60Hz / 30fps 上限；本机测试时为电池供电且用户前台窗口遮挡桌面。

## 决策

1. **默认渲染后端改为 CSS 合成后端**（`renderer: "auto" | "css"`）：
   - 每个角色图层是一个绝对定位的 `<img>`，每帧只更新需要动的图层的 `transform`（字符串有变化才写入），静态图层零重绘；眨眼通过切换已加载的 `eyes-open/closed` 两套 `<img>` 的 opacity 实现。
   - 由 WebKit 合成线程负责 GPU 合成，不每帧提交 WebGL/Canvas 绘制命令。
2. **PixiJS WebGL 与 Canvas2D 保留为可选后端**（`--renderer pixi` / `--renderer canvas`），用于后续高质量特效、Live2D/Spine 或视频层融合，不作为 v0.1 默认。
3. **命中掩码改由原生 Swift 生成**（`HitMaskBuilder`，150×190 alpha 位图，从角色包当前表情的分层 PNG 合成），不再依赖 Web 侧 canvas 像素读取；Web 桥接消息白名单精简为 `ready / fps / click / log / error`。
4. **本地资源使用自定义只读 scheme `aijiang://stage/`**（`WKURLSchemeHandler` 仅映射舞台目录，拒绝 `..` 与远程地址），替代 `file://`，保证 canvas/WebGL 不被跨源安全策略拦截；CSP 保持无 `unsafe-eval`（Pixi 后端通过 `pixi.js/unsafe-eval` 模块切到静态 uniform 同步）。
5. **按可见性分级渲染与事件驱动命中**：
   - 状态机优先级：停用 > 暂停 > 锁屏 > 遮挡 > 空闲 > 电池/低电量 > 待机；目标帧率 0（停用/暂停/锁屏/遮挡/空闲）/ 15（电池）/ 30（待机）；0fps 仍绘制并保留静态首帧，用户恢复活动后回到 30fps。
   - 帧调度：≥ 3fps 用 `requestAnimationFrame` 按 `1000/fps - 4ms` 降频；≤ 2fps 用 `setTimeout`（避免 rAF 空转）；0fps 停止调度。
   - 命中测试由全局鼠标事件 + 0.25 s 安全定时器 + 光标位置变化判断驱动；光标进入角色区域 boost 3 s、点击 boost 5 s；静止光标不再 20 Hz 轮询。

## 依据（2026-12-22 实测）

环境：macOS 27.0 (26A428) arm64，Apple M5 Pro，主屏 1512×982@2x，单角色，目标 30fps，光标静止。测量口径：外部 `ps` cputime 差分 / 墙钟（100% = 1 核）+ 进程树与本次新产生的 WebKit XPC 的 RSS 之和；预热 5 s、采样 36 s、间隔 3 s。可见性测量在置顶浮层（level 3）下进行（主屏桌面被用户窗口覆盖，见报告 §测量条件）。

| 后端 | 实测 fps | 待机 CPU（均 / 峰） | RSS 均值（max） | 10 分钟长测 | 预算结论 |
| --- | --- | --- | --- | --- | --- |
| **CSS 合成（默认）** | 30.5（29–31） | **5.02%** / 5.55%（60 s 复测 5.09%） | **159.6 MB**（177.2） | 见报告（60 s 与 10 min 复测） | **达标**（≤8%、≤300 MB） |
| Canvas2D | 30.5（30–31） | 8.26% / 9.47% | 218.6 MB（223.5） | 未测 | 略超 8% |
| PixiJS WebGL | 30.5（30–31） | 12.20% / 13.76% | 183.7 MB（187.5） | 未测 | 超 8% |

- 默认 CSS 后端 60 s 复测：CPU 5.09%（4.58–5.57%）、RSS 137.0 MB（132.1–146.9）、fps 30.6；分解：AijiangStage 2.07%、WebKit.GPU 0.52%、WebContent 2.07%、Networking 0%。
- 10 分钟待机长测：CPU 4.96%（2.38–5.74%）、RSS 127.3 MB（111.8–173.1）、fps 30.6（29–31），无泄漏/漂移。
- 多状态（CSS 默认后端）：空闲 0fps（按 PLAN「空闲降到 0–5 fps 或完全暂停」取完全暂停，保留静态首帧）CPU 0.34%；遮挡 0fps CPU 0.23%；模拟锁屏期间 CPU 0.24%；停用 CPU 0.00%（窗口销毁）；电池策略 15fps CPU 4.27%、fps 15.3。均 ≤ 预算，遮挡/锁屏/空闲相对待机降幅 93–100%，满足 ≥90%。
- PixiJS 后端即便使用 `pixi.js/unsafe-eval` 静态 uniform、按帧只更新矩阵、`autoStart=false` 手动渲染，CPU 仍 12.20%，与 spike（11–13%）一致；Canvas2D 因每帧上传整幅纹理 + CPU 光栅化 GPU 进程 3.72%，8.26% 略超预算。**未放宽预算，按数据选择 CSS 作为默认后端。**

## 后果

- 正面：待机性能稳定达标（CPU 5% 左右、内存 ~140–175 MB），实现简单、无 WebGL 上下文与纹理上传开销；CSP 更严；命中掩码原生生成，不受 Web 安全策略影响。
- 负面/约束：
  - CSS 后端适合分层 PNG + 参数动画（translate/rotate/scale/opacity）；复杂逐帧特效、着色器、Live2D/Spine 或视频叠加后续需要 PixiJS/原生层，并要重新做性能验收。
  - 每层是一个合成层，图层数很多（>16）时合成开销会上升，角色包校验限制图层数（≤64）且默认包 8 层；后续导入更多图层需实测。
  - 点击反馈的爱心是独立 DOM 覆盖层（WAAPI 760 ms 后移除），截图时需在点击后 0–300 ms 内采集。
- 后续复测：每次发布仍需按 PLAN 7.3 记录待机/工作/全屏遮挡/锁屏四场景数据；10 分钟以上长测已在 v0.1 迭代 1 执行（见报告）。

## 备选

- **默认 PixiJS WebGL 并优化到 ≤8%**：在当前 WKWebView + 透明桌面层 + 30fps 下未达预算；继续优化空间有限（spike 裸最小页已 11.19%），若后续必须 WebGL，需要与用户确认调整帧率/预算或换外壳。
- **Canvas2D 默认**：CPU 8.26% 略超，内存最高（218.6 MB），无优势。
- **全原生 Core Animation 渲染**：性能更好但失去 Web 渲染层复用与角色包/设置面板生态，与 ADR-0002 分工不符，未采用。
- **页面内 `<video>` 透明视频**：WKWebView 受手势策略限制且不支持 VP9 alpha（spike），透明视频继续走原生 `AVPlayerLayer` + HEVC alpha，放入后续迭代。
