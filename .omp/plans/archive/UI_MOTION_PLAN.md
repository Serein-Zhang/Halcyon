# 清晏 UI 第二阶段精修计划（v2）

状态：**已实施并完成当前可后台执行的验收。** 构建、针对性检查、静态截图、连续位移与原生 AX 证据见 `UI_HANDOFF.md`；前台光标动效、菜单栏弹窗、120 Hz 等未测项明确保留，不宣称全量现场通过。第 9 节保留为实施分工记录。v2 取代 GPT-6.1 Sol 起草的 v1。

用户已实测确认：侧栏与卡片有悬停反馈、图表能看到竖线、整体方向满意。这些是有效验收，不再重复验证；要解决的是动效品质，不是推翻布局。

## 0. 对 v1 的审查结论

v1 方向正确的部分保留：先恢复模块、不造假后端、CPU 问题留给核心分支、不承诺硬件 VRR、电池严重度与充电方向分开、只给可点击卡片做强反馈。以下在 v2 修正：

| # | v1 问题 | v2 处理 |
|---|---|---|
| 1 | 自相矛盾：§4 允许曲线尾段「有界收敛」，§10 又要求「已显示段不会因追加样本变形」 | 精确定义：只有最新一段在变成历史的那一刻做一次有界整形（位移上界见 §4.3），更早的历史永不改变 |
| 2 | 用显示链接逐帧回调，主线程每帧算几何、改图层 | 改为 Core Animation 驱动：每个采样提交一组线性动画，系统合成器逐帧插值。主线程每帧零工作，天然跟随 60/120 Hz 与 ProMotion |
| 3 | 延迟取舍摇摆（调查稿写 2T+0.5 s，计划写 1T） | 定为 Δ = T̂ + 抖动余量（2 s 采样约 2.2–2.5 s），并给出停供、追赶、重锚规则 |
| 4 | 侧栏「硬切」只归因于时长 | 补根因：hover 底色用绝对色 `surfaceRaised`，在侧栏与弹窗的半透明材质上几乎不可见。改为材质相对叠加令牌，弹窗读数、传感器行、按钮一并修好 |
| 5 | 模块恢复没有可执行契约 | 给出协议、状态、注入点、页面组成、菜单编号、测试与核心分支交接文档 |
| 6 | 自定义分段控件没解决无障碍 radiogroup 与键盘 | 规定 `accessibilityRepresentation` 路线与 AppKit 兜底；验收检查 `radiogroup: 风扇模式` |
| 7 | 验收多为口号（「顺滑」「不外推」） | 改为可断言：调度器与几何纯函数测试、现场连续截图位移、`sample` 主线程无每帧栈、隐藏后动画数为 0 |
| 8 | 模块恢复与其它工作串行 | 文件无重叠，Phase A 四路并行；模块恢复仍是第一个集成提交的交付 |
| 9 | 图表脚注「曲线截至 HH:mm:ss · 延迟约 X 秒」 | 去掉。右缘仍标「现在」（滞后恒为一个采样周期量级），精确样本时间放悬停与无障碍值 |

## 1. 目标与边界

1. 先恢复空间透镜、日常工具的入口与后端接入契约，再做图表与动效精修。恢复的是真实入口和状态呈现：后端未接入时明确显示，没有假扫描结果、假进度、只改自身外观的开关。
2. 网络诊断只在产品路线图，未登记为 `AppModule`，本次不扩。
3. CPU 超预算继续由核心分支处理（`../CPU_HANDOFF.md`）。本轮新增效果必须：主线程无每帧工作、窗口隐藏即停、不提高硬件采样率、不让隐藏视图常驻刷新。预期图表改造会降低每次采样的重绘成本，但不以此宣称达标。
4. 不改风扇控制逻辑、确认流程、助手安装、权限行为；未接入模块不发起系统设置更改、磁盘扫描或删除。
5. 用户举的例子视为一类问题，按 §8 清单全局排查。

## 2. 问题定位（源码证据 + 用户观察）

| 对象 | 证据 | 根因判断 |
|---|---|---|
| 图表逐采样跳变 | 各页以最新样本为 X 域右端（`DashboardView.swift:18-21`、`BatteryPowerView.swift:17-20`、`HistoryCard.swift:24-27`、`MenuBarPanel.swift:141-143`）；`LiveChart.swift` 在采样到达时整体替换快照并禁用路径动画 | 缺的是**时间连续性**：整条曲线每个采样瞬移一个样本宽度。`.monotone` 只管曲线形状 |
| 侧栏悬停硬 | `FoundationComponents.swift:557-585`：hover 填充 `surfaceRaised`（浅 #F8F9FB / 深 #1C2027），0.12 s | 侧栏是系统半透明材质，绝对色填充对比接近 0；时长短且进出对称；文字/图标不随悬停提亮 |
| 卡片反馈单一 | `FoundationComponents.swift:144-180` 只按布尔 hover 换整块底色 | 没有指针坐标，无局部光照 |
| 分段控件老旧 | `FoundationComponents.swift:460-491` 是原生 `.segmented` Picker + `.tint(accent)`；12 处调用共用 | 活动窗口下选中块是深色实底白字，Yosemite 时代外观；浅色 accent `#076F91` 为满足文字 4.5:1 而深，当填充色显得沉 |
| 设置分类 | `SettingsView.swift:57-61` 八个分类塞进同一个等宽分段条 | 分类导航与二选一筛选不是一种交互 |
| 电池趋势灰 | `BatteryPowerView.swift:121-128, 277-280` 电量线与电池功率线显式 `textSecondary`；概览 `DashboardView.swift:70-73` 用 `power` 金 | 跨入口不一致；100% 水平线是真实数据，不该为动感造波动 |
| 面板走势冻结风险 | `MenuBarPanel.swift:163` 把走势 `.surfaceIsActive` 写死 `false` | 弹窗开着时走势可能不更新；需实机确认 |
| 强调色一色多用 | `DESIGN.md` §3.2：accent 同时用于文字、选中底、开关、按钮填充 | 为文字对比度选的深色被铺成大面积填充 |

## 3. Phase A：恢复模块入口与后端契约

### 3.1 路由与设置

- `SidebarPage` 恢复 `.spaceLens`、`.dailyTools`（rawValue 与 `AppModule` 一致，旧偏好键 `halcyon.module.<raw>` 直接复用）。标题「空间透镜」「日常工具」，符号 `internaldrive`、`wrench.and.screwdriver`。
- `SidebarSection` 新增「工具」组放这两页，排在「控制」之后；`AppModule.page` 恢复为非可选。
- `PageHost` 路由到真实页面 `SpaceLensView`、`DailyToolsView`（新文件）。
- `AppDelegate` 视图菜单显式编号：概览⌘1 性能⌘2 散热⌘3 电源⌘4 折扇⌘5 空间透镜⌘6 日常工具⌘7 帮助⌘8（即重构前编号）；设置 ⌘, 不变。
- `SettingsView.modules` 去掉对两模块的过滤；行描述换成真实能力说明，并显示后端状态胶囊（「后端未接入」/「需要权限」/「就绪」）。关模块仍走现有 `applyModules` 与回概览逻辑。
- 概览不为它们加卡片（无数据可摘要）。

### 3.2 HalcyonCore 契约（无 UI 依赖，由组合根注入）

```swift
package enum ModuleBackendAvailability: Equatable, Sendable {
    case unavailable(reason: String)      // 尚未接入 / 平台不支持
    case needsPermission(detail: String)  // 如完全磁盘访问
    case ready
}

package enum SpaceLensScope: Equatable, Sendable { case startupVolume, folder(URL) }
package struct SpaceLensNode: Identifiable, Equatable, Sendable {
    package let id: URL; name: String; size: Int64?; children: [SpaceLensNode]; isProtected: Bool
}
package enum SpaceLensEvent: Equatable, Sendable {
    case progress(scannedBytes: Int64, items: Int)
    case finished(root: SpaceLensNode, unreadable: [URL])
}
package protocol SpaceLensService: AnyObject, Sendable {
    var availability: ModuleBackendAvailability { get }
    func scan(_ scope: SpaceLensScope) -> AsyncThrowingStream<SpaceLensEvent, Error>  // 终止迭代即取消
}

package enum DailyTool: String, CaseIterable, Sendable { case keepAwake, hideDesktopIcons, showHiddenFiles }
package enum DailyToolState: Equatable, Sendable {
    case unavailable(reason: String), inactive, active(until: Date?), failed(String)
}
package protocol DailyToolsService: AnyObject, Sendable {
    var states: AsyncStream<[DailyTool: DailyToolState]> { get }
    func activate(_ tool: DailyTool, until: Date?) async throws
    func deactivate(_ tool: DailyTool) async throws
}
```

- 应用内默认实现 `UnavailableSpaceLensService` / `UnavailableDailyToolsService`：`availability = .unavailable(reason: "后端尚未接入")`，`scan` 立即抛错，`activate` 立即抛错。这是「能力不可用」，不是返回成功或空数组的替身。
- 注入：SwiftUI 环境键 `\.spaceLensService`、`\.dailyToolsService`，在 `AppDelegate.hosted(...)` 与 `UISnapshotRenderer` 注入。核心分支接入时只需换注入对象。
- 名称可由实现者微调，但状态划分（未接入 / 需权限 / 运行中 / 失败 / 有结果；工具的 未接入 / 关闭 / 启用至某时 / 失败）必须保留。

### 3.3 页面组成

**空间透镜**：`PageScaffold`（标题 + 一句说明）→ 状态卡（能力状态、权限说明：用户目录无需授权即可扫描，完全磁盘访问后范围更大）→ 范围选择 + 「开始扫描」（`availability != .ready` 时禁用，旁注原因）→ 结果区：无结果时 `EmptyStateView`；有结果时按大小排序的大纲列表（名称、大小、不可读/受保护标记），可展开子级。矩形树图与删除（只进废纸篓、受保护目录只读）留待后端落地后再做，本次不实现、不放假按钮。

**日常工具**：三行工具（保持唤醒 + 可选时长、隐藏桌面图标、显示隐藏文件），每行：名称、用途一句、当前状态文字、开关。`unavailable` 时开关禁用并显示原因；`active(until:)` 显示到期时间；页脚说明「清晏退出时恢复本应用做过的更改」。开关只调用 `activate/deactivate`，状态只来自 `states` 流，不做本地乐观状态。

### 3.4 交付物与验收

- 新增 `.omp/plans/MODULE_BACKEND_HANDOFF.md` 给核心分支：协议、状态语义、注入点、产品约束（完全磁盘访问、删除只进废纸篓、系统保护目录只读、退出恢复只撤销本应用的改动、不经特权助手）。
- 测试：`AppModelTests` 覆盖分组/可见性/关闭回退；默认服务报告 `unavailable`；两页浅/深/窄截图；用测试内的脚本化 `ready` 服务（固定小树、固定状态）渲染「有结果」与「启用中」状态的截图，证明后端一到页面即可用。
- `swift build`、`swift test`、本地化检查通过；设置里开关两模块时侧栏与视图菜单同步；⌘6/⌘7 生效；任何地方不出现假数据。

## 4. 连续图表：Core Animation 驱动的时间播放

### 4.1 决定

- 采样频率不变。曲线右缘显示时间 = 当前时间 − Δ，Δ = T̂ + 抖动余量，T̂ 为实测采样间隔的滑动均值（设置值只作种子），余量取近期到达抖动的上分位，钳在 150–600 ms。2 s 采样约 2.2–2.5 s。
- 曲线以 1× 真实时间连续左移，新一段在右缘逐渐显露。数字读数、图例当前值、状态词、告警全部实时，不经缓冲。
- 不外推、不预测、不抹峰、不跨缺口补线、不改任何样本值与时间。
- 每帧工作全部交给 Core Animation：主线程只在**采样到达**时提交一组同步的线性动画；合成器按显示器实际节奏插值（60/120 Hz、ProMotion、跨屏均不需应用侧配帧）。应用不承诺具体帧率，也不改系统刷新率。
- 现场直播图（`LiveChart`、`Sparkline`）的绘图部分不再用 Swift Charts；网格、刻度、图例、阈值线、浮窗用 SwiftUI（只在采样/布局事件更新），轨迹、面积、端点、扫描线用 CA 图层。风扇曲线编辑器等静态图不动。对外 API 保持不变（可加默认参数）。

### 4.2 插值与延迟的取舍（为什么是一个周期）

- 标准单调三次 Hermite（Fritsch–Carlson/Butland）在样本 k 的切线需要样本 k+1。严格「任何已显示像素永不变」需要两周期延迟（5 s 采样达 10 s），否决。
- 纯因果切线（只用历史）在极值处必然过冲或出现折角，违反「不出现不存在的峰值」，否决。
- 采用：一个周期延迟。正在显露的最新段 [t_{k−1}, t_k] 使用**临时右切线**（取进入割线，并按 Fritsch–Carlson 圆条件相对已定左切线收缩，保证临时段单调无过冲）；样本 k+1 到达时右切线改为最终值，该段用 350 ms easeOut 的 `path` 动画整形一次，之后并入历史、永不再变。

### 4.3 可断言的不变量

- 整形位移上界：Hermite 基函数 h11(u)=u³−u² 的极值 4/27，故该段任一点位移 ≤ 0.148 × |最终切线 − 临时切线| × T。平滑信号为亚像素；急转处几像素、350 ms 内完成、只发生在最靠右那一段。
- 比最新段更早的任何段：路径元素逐位相同（测试对元素数组取哈希比较）。
- 曲线经过每个样本的原值；每段在其两端样本值之间，割线非零时单调。
- 显露位置永不超过已收到的最后样本时间。

### 4.4 图层与提交

每个系列：历史层（stroke + 面积渐变蒙版）、整形层、显露层各一组；外加视口裁切层、端点层、扫描线层。坐标以「纪元时间 × 像素/秒」为 x，纪元定期重定（|x| > 1e5 pt 时），避免浮点精度问题。

采样 k 到达时的一次提交（`CATransaction` 关闭隐式动作）：
1. 历史层追加已整形完成的段 [t_{k−3}, t_{k−2}]（重建路径一次，无动画）。
2. 整形层：段 [t_{k−2}, t_{k−1}] 从临时几何到最终几何的 `path` 动画 350 ms；完成后并入历史层并清空（时间上远小于 T，无重叠双描）。
3. 显露层：设为段 [t_{k−1}, t_k] 的临时几何，位于视口右侧之外，随平移进入。
4. 平移：滚动层 `transform` 从**当前呈现值**线性动画到目标值，目标 = 本次提交时刻 + T̂ 时右缘应处的时间。稳态为纯平移；`fitsDataSpan` 增长期为以右缘为锚的横向缩放（一个周期内线性近似，误差可忽略）。
5. 端点：视口右缘固定 x，y 用关键帧沿显露段采样（≥16 点、等时间间隔）同步动画。
6. 面积：顶部 22% → 底部 0% 的 `CAGradientLayer` 以对应形状为蒙版；三层共享同一渐变定义。

调度规则（纯函数 `ChartPlaybackScheduler`，可测）：
- 目标永远按绝对时间表（右缘 = 墙钟 − Δ），不按「上次 + 1/60」累加。
- 样本早到：从呈现值接续，速度略 >1×；迟到不超过余量：动画已停在最后样本，新动画以 ≤1.25× 补回欠账；欠账 > T̂（休眠、长停供）：重锚，缺口按现有 `SeriesPoint.segment` 断线，不追赶。
- 余量不足导致曲线末端离开右缘：端点随曲线末端停住，空出的右侧即「等待新样本」，不写文字；下一样本到达后按上述规则接续。
- 首个样本只画端点；第二个样本起开始显露。
- 采样间隔设置变化：T̂ 重新播种，Δ 在下一提交生效。窗口尺寸变化：按时间重算所有路径并从同一显示时间续播。
- 切换系列（如温度/负载）：旧系列图层 200 ms 淡出、新系列淡入，不重播路径。
- Y 域仍只在采样事件按现有滞回更新（`YAxisDomainCalculator`）；重标定时三层同时做一次 ≤250 ms 的 `path` 动画（段结构不变，元素数一致），刻度文字用 `standard` 过渡。

### 4.5 悬停、标注、可见性

- 扫描线固定在光标 x（屏幕位置），数据从下面流过；浮窗显示光标下最近样本的精确时间与原值，在鼠标移动和采样提交时重算，缺测为「—」。不逐帧更新。
- 右缘标签保持「现在」，左缘保持「−1 分」等；延迟恒为一个采样周期量级，与数据粒度相同。图表无障碍值与帮助文案说明「曲线比读数晚一个采样周期」。图例当前值 = 最新样本（实时）。
- `surfaceIsActive == false`（窗口隐藏、弹窗关闭）：移除全部动画、停止提交，`animationKeys()` 必须为空；恢复可见时按历史重建并从当前显示时间续播，不补播。`MenuBarPanel.swift:163` 改为使用弹窗真实可见性。
- 「减少动态效果」：不做平移/显露/整形动画，每个采样原子更新一次（即今天的步进），端点不弹。
- 离屏截图渲染的是模型值（每段显露到最后样本），用于静态验收；连续性只在真实窗口验证。

### 4.6 测试

- `MonotoneHermite` 纯函数：切线、临时切线收缩、过样本点、无过冲、位移上界。
- `ChartPlaybackScheduler` 纯函数，脚本化到达序列：规则 2 s、±300 ms 抖动、早到、单次 3 s 迟到、60 s 休眠缺口、间隔 2→5 s 切换。断言：速度 ∈ [1, 1.25]（重锚除外）、显露不越过最后样本、历史段哈希不变、Δ 收敛、Reduce Motion 下无动画计划。
- 现场：以 100 ms 间隔连续截图 3 s，曲线特征点的 x 位移与时间线性相关（R² 阈值）且无回跳；`sample` 5 s 的主线程栈中不出现本次新增类型的每帧回调；隐藏窗口后动画键为空。

## 5. 悬停反馈：侧栏、卡片与全局令牌

### 5.1 材质相对令牌（修根因）

- 新增 `DesignTokens.Colors.hoverFill = primary 6%（浅）/ 8%（深）`、`pressFill = 10% / 12%`，替代所有用 `surfaceRaised` 作悬停/按压底色的地方：侧栏行、底部设置/帮助行、弹窗三列读数按钮、传感器行、Quiet/Soft 按钮。`surfaceRaised` 只保留给不透明卡片的提升态。
- 动效令牌新增 `hoverIn = easeOut 0.14 s`、`hoverOut = easeOut 0.20 s`；底层形状常驻、只动透明度，不做条件插入。

### 5.2 侧栏行

- 悬停：底色 `hoverFill` 淡入；文字与图标由 `textSecondary` 提亮到 `textPrimary`，同一时长。移出按 `hoverOut`。快速扫过以最新状态为准，不排队。
- 按压：`pressFill` + 缩放 0.985（`standard`），Reduce Motion 只变色。
- 选中态不变（accent 12% 底 + accent 文字/图标），用 `standard` 交叉淡入；不做跨分组滑动指示条。
- 行高、基线、方向键、焦点环、快捷键不变。

### 5.3 卡片指针微光（仅 `action != nil` 的卡片）

- 新文件 `PointerGlow`：`onContinuousHover(coordinateSpace: .local)` 驱动，状态只在该子视图内，放在 `DesignCard` 背景层、按卡片圆角裁切、`allowsHitTesting(false)`。
- 光：`RadialGradient` 半径约 160 pt，中心 accent 7%（浅）/ 14%（深）到透明；深色另加 1 px 内缘高光（白 30% → 0）随指针靠近的边变亮；浅色不加缘光。进入/离开 180 ms 淡入淡出；移动不做插值延迟（直接跟手）。
- 不改变文字对比、不盖曲线与扫描线、不加 3D 倾斜/晃动/彩虹描边、无常驻计时器；Reduce Motion 时为固定在中心的静态微光（50% 强度）。
- 不可点击卡片保持现有提升态（改用新令牌后在材质上也可见），不加光。

## 6. 选择控件与强调色角色

### 6.1 `SegmentedControl`（API 不变，12 处调用自动升级）

- 槽：`hoverFill` 级别的中性底 + hairline，圆角 8，高 28（`.small` 24）。
- 滑块：浅色 `surface` + y1 blur2 黑 8% 阴影；深色 `surfaceRaised` + 1 px 顶缘高光；圆角 6，内缩 2。选中切换用 `standard` 弹簧滑动（`matchedGeometryEffect`）；连续点击可打断，以最后一次为准。
- 标签 13 pt medium，选中 `textPrimary`，未选 `textSecondary`，悬停未选项提亮；不改字重，避免宽度跳动。无 accent 实底。
- 滑块位置只由绑定值决定，点击只调用 setter；风扇模式的异步确认、拒绝回弹语义自动保持。禁用 40% 透明。
- 键盘：`focusable` + ←/→ 切换 + 焦点环。无障碍：`accessibilityRepresentation { Picker(.segmented) }` 并保留标签。**A3b 的第一步**是在离屏 AX 树与真实弹窗验证角色仍为 `radiogroup`、子项为 radio button、名称「风扇模式」；若 SwiftUI 表示法给不出该角色，改用 `NSViewRepresentable` 自绘 `NSControl`，显式设置 `accessibilityRole = .radioGroup` 与子项 `.radioButton`。

### 6.2 `CategoryTabs`（设置分类专用）

- 与 6.1 同一滑块机制，但按内容宽度排列、左对齐、不铺满；标签内边距 10×6。
- 内容超宽（窄窗 + 英文）时单行横向滚动，两端渐隐，选中项自动滚入可见区；不截断、不换两行。
- 切换分类时内容用现有 `page` 过渡，保持阅读位置与焦点；页面高度不随弹簧抖动。
- AX 同样用 Picker 表示法。

### 6.3 强调色拆角色

- `accentText`：现值，文字/图标用，≥4.5:1。
- `accentFill`：更饱和略亮的翠羽，用于开关 on 态、滑杆、焦点环、深色主按钮；作为 UI 组件 ≥3:1。候选浅色 `#0A7A9F` 一带，由现有对比度单测定值。
- `accentSurface`：`accentFill` 12%，选中行底、标签胶囊底。
- 浅色主按钮（「应用」「切回自动」）：`accentText` 实底 + 白字（满足 AA）；深色用 `accentFill` 实底 + 深字。数据系列色不随之改。
- 「深得有高级感」靠：更少的大面积实底、滑块材质、精确的对比度，而不是把所有蓝调浅。

## 7. 电池趋势

- 有效电量历史与电池功率线统一用能量类别色 `power`（香槟金）；正常读数 `textPrimary`；灰色只表示未知/缺测（断线 +「—」）。
- 电量迷你图固定 0–100 并内缩线宽，100% 的水平线完整可见地贴顶；不放大噪声。
- 拆 `BatteryLevelSeverity`（≤10% 危急、≤20% 注意、其余正常、未知）与 `ChargeStatus`（充电/满电/接通未充/放电/未知）：低电量警示落在读数与胶囊；绿色只用于充电图标/徽章；8% 且充电时两者并列显示。
- 电量无效回退瓦数时：标题、单位、曲线、颜色四者一致。

## 8. 同类问题清查表

| 类别 | 位置 | 处理 |
|---|---|---|
| 分段控件 | `AutomationRulesSection:640`、`BatteryPowerView:29`、`DashboardView:84`、`FanControlView:603,1254`、`HistoryCard:31`、`MenuBarPanel:338`、`PerformanceView:26`、`SensorDetailView:46`、`SensorsView:330`、`SettingsView:57` | API 不变自动升级；`SettingsView:57` 换 `CategoryTabs`；清理残留 `.labelsHidden()` |
| 悬停底色 | 侧栏行、底部行、弹窗 `PanelReading`、传感器行、Quiet/Soft 按钮 | 改 `hoverFill/pressFill` |
| 现场直播图 | 所有 `LiveChart`、`Sparkline`（概览、性能、散热、电源、折扇、详情、弹窗、读数磁贴） | 共享播放引擎 |
| 电池颜色 | 概览磁贴、电源页两条线、小组件（如有电量线） | 统一 `power` |
| 强调色实底 | 主按钮、开关、滑杆、选中行 | 按 6.3 角色替换 |

## 9. 执行分工（重启后一条「继续」即启动）

模型路线按项目规则：实现与设计判断 `halcyon-ui`（GPT-6.1 Sol high，Fast）；清单型任务 Luna xhigh；视觉/实机复核 `halcyon-visual` / `automation`（Terra）。每个代理独立工作树、独占文件、不提交；主会话集成、运行一次最窄检查、提交。

### Phase A（四路并行，无文件重叠；A1 最先集成提交）

| 代理 | 独占文件 | 交付 |
|---|---|---|
| A1 `ModulesRestore` | `HalcyonCore` 新契约文件、`AppModel.swift`、`MainWindowView.swift`（PageHost）、`SettingsView.swift`（仅 modules）、`AppDelegate.swift`（菜单编号 + 注入）、新 `SpaceLensView.swift`/`DailyToolsView.swift`、`AppModelTests`、`MODULE_BACKEND_HANDOFF.md`、`_pending/ModulesRestore.strings` | §3 全部 |
| A2 `ChartPlayback` | `LiveChart.swift`、`Components.swift`（Sparkline）、`SurfaceActivity.swift`、新 `ChartPlayback*.swift`、`MenuBarPanel.swift`（仅 :163 可见性一行）、`Tests/HalcyonUITests/Chart*` | §4 全部，对外 API 不变 |
| A3a `HoverTokens` | `DesignTokens.swift`、`FoundationComponents.swift`（SidebarRowButtonStyle、DesignCard）、`ButtonStyles.swift`、新 `PointerGlow.swift`、`DesignFoundationTests`、`FixFoundationTests` | §5、§6.3 令牌与对比度测试 |
| A3b `SelectionControls` | 新 `SlidingSegmentedControl.swift`、`CategoryTabs.swift`、`UISnapshotRenderer.swift`（画廊加新控件） | §6.1、§6.2；按 §6.3 的令牌名编码，最终把 `FoundationComponents.SegmentedControl` 替换为新实现这一步由主会话集成时做 |

### Phase B（A 集成提交后并行）

| 代理 | 独占文件 | 交付 |
|---|---|---|
| B1 `PagesAdapt`（Sol） | `SettingsView.swift`（换 `CategoryTabs`）、`BatteryPowerView.swift`、`DashboardView.swift`（电池磁贴）、残留 `.labelsHidden()` 的页面 | §6.2 接线、§7、§8 页面侧 |
| B2 `DocsL10n`（Luna） | `en.lproj/Localizable.strings`、`docs/DESIGN.md`、`UI_HANDOFF.md`、`CHANGELOG.md` | §11 |
| B3 `LiveVerify`（automation） | 无源码 | §10 现场项；用户已授权退出/重启 App |

## 10. 验收

- 构建/测试/本地化检查通过；`swift test` 含 §3.4、§4.6 的新测试。
- 模块：侧栏/菜单/设置三处同步；两页浅/深/窄截图；无假数据；⌘6/⌘7。
- 图表（现场）：连续截图位移线性、无回跳；切换系列淡入淡出；悬停浮窗时间与值正确；隐藏窗口后 `animationKeys()` 为空；`sample` 无每帧主线程栈；Reduce Motion 下回到步进。
- 控件（现场 + AX）：滑块平滑、快速反向切换可打断、禁用态、键盘 ←/→、弹窗 `radiogroup: 风扇模式` 仍可被自动化选中；风扇模式拒绝时滑块回弹。
- 悬停（现场）：侧栏在浅/深半透明材质上肉眼可见的淡入淡出与文字提亮；卡片微光跟手、不盖曲线；弹窗读数按钮悬停可见。
- 电池：100% 稳定、低电量、充电、低电量且充电、缺测、瓦数回退六种状态截图一致且真实。
- 视觉复核：900 pt 与宽窗、浅/深、中/英长标签、Reduce Motion；普通文字仍 ≥4.5:1。
- 未在对应显示器上测的（如 120 Hz 屏）明确标「未测」，不以静态截图宣称帧率。

## 11. 文档更新（随 Phase B）

- `DESIGN.md` §2：恢复「工具」组与两模块；§3.2：accent 三角色；§6：以「时间播放」规则替换「追加数据不重播路径动画」；§7：新增 `hoverIn/hoverOut`、滑块与微光规则；§4：电池能量色说明。
- `UI_HANDOFF.md`：实施结果、现场证据路径、未测项。
- `CHANGELOG.md`：用户视角一条。
- `MODULE_BACKEND_HANDOFF.md`：Phase A 产出，供核心分支接入。


参考：
- https://developer.apple.com/documentation/appkit/nsview/displaylink(target:selector:)（备选，v2 不依赖）
- https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframeraterange
