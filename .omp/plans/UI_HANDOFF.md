# 界面工作交接（2026-11-27）

写给接手界面工作的代理。先读 `docs/DESIGN.md`，再读本文件。本文件里的「审美规则」是硬性约束，不是建议：拿不准时照规则做，不要自由发挥。

## 一、现状

原有界面基线为提交 `a53eb42`。本轮续作另修改打包脚本、读数字形测量与传感器惰性布局，尚未提交；不能再把工作区描述为干净。最后一轮 `sh Scripts/build-app.sh && sh Scripts/render-ui-snapshots.sh` 通过，App Intents、小组件和应用签名校验均完成；截图测试 1 项通过。已打开本轮传感器浅色、深色、窄版与全长图检查，无数字截断或重叠。

已完成：

- **用户配色**（`Sources/HalcyonUI/Palette.swift`，设置卡片 `Sources/SereinFan/AppearanceSection.swift`）：14 个 `PaletteRole` 可单独设色，存于 `halcyon.appearance.*`。`Theme.cpu`、`Theme.warning` 等是读调色板的计算属性，**不要**缓存进 `static let` 或全局 `let`。`Theme.heat` 已改名 `Theme.warning`。
- **温度渐变**（`TemperatureScale.stops` / `valueColor`，`Theme.swift`）：默认绿→黄→红，可切回分段。
- **按负载着色**（`LoadScale`，`Theme.swift`）：读数用 `LoadScale.status(...)`（正常时返回 nil，保持主文字色），条用 `LoadScale.color(..., base: 模块色)`。
- **平滑动画**（`ValueLayers.swift`、`LiveSeries.swift`、`HistoryCharts.swift`）：条、圆环、标记在约 0.9 个采样间隔内线性滑动；图表与趋势线晚一个采样间隔显示并连续滚动。全部走 Core Animation。
- **读数布局缓存**（`ValueLayers.swift`）：尺寸测量按文字、字体、单位缓存；颜色变化不重新测量，尺寸不变不使整页布局失效。`sample` 栈中原有的重复 `RollingTextView.Layout.init` 热点在缓存版汇总中消失；这不等于总 CPU 已达标。
- **传感器惰性布局**（`SensorsView.swift`）：分组及卡片行使用 `LazyVStack`，采样和历史口径不变；最终版本已打包并通过离屏截图，尚未在运行进程中复测。

## 二、没验证的和已知问题（按优先级）

1. **打包阻塞已修复。** `Scripts/build-intents-metadata.sh` 原来写死 `-package-name halcyon`；当前检出目录的 SwiftPM 包身份为 `halcyon_ui`（由构建清单核实）。脚本现按目录推导身份，不扩大 `HardwareSnapshot` 的 `package` 访问权限。`shellcheck` 与完整 release 打包通过。
2. **实机验收仍未全部通过**（不点风扇模式）：
   - 用户确认全速由本人操作，并允许打断界面操作继续验收，但本轮保留风扇与规则、不退出或重启。Terra 已在惰性布局版 PID 3673 中验证 CPU 紫→蓝后色井／侧栏即时更新并恢复紫；渐变／分段温标和读数布局通过并恢复渐变。风扇仍全速 7,800 / 7,800 RPM，规则开关仍开、无启用的具体规则。
   - 系统自定义取色井：后台 AX／窗口点击均未观察到面板。主线程随后取得宿主现场控制授权，按实际截图位置执行前台窗口点击，仍未观察到面板，CPU 配色保持紫色，已在 `finally` 释放控制。拖动取色仍未验收；该结果不能区分临时面板失焦与业务控件缺陷，不宣称通过或失效。
   - 新进程补查已不按 app 过滤，全局窗口列表及清晏截图中仍未观察到取色面板或浮层；不能排除其他 Space。子代理前台控制请求为 `no-ui`，未继续接管。CPU 仍为 `System systemPurpleColor`／紫色，本轮未改色。证据：`/var/folders/43/mw3_0fzj2tsc6qqsg87hrjx00000gn/T/omp-computer-15df12e2d0cbe0be.png`。自定义色选择与拖动同步保持未验证，不再重复空点击。
   - Terra 在传感器／性能页各取 6 帧，跨度约 5.3／4.7 秒，曲线始终可见并左移；稀疏捕获仍不能证明逐帧流畅或排除短暂闪跳。
   - 惰性布局版（尚不含随后新增的状态去重）实机 CPU：窗口 2123×1102、应用采样 2 秒，按单核满载 100% 口径，使用 `/usr/bin/top -pid 3673 -l 6 -s 1 -stats pid,cpu,mem`，测量期间不截图／导航，首个基线不计。传感器后五值 2.3／8.2／0.0／10.0／0.0%，算术均值 4.10%；性能后五值 0.0／7.8／0.0／7.5／0.0%，均值 3.06%，均未达 2% 预算。传感器末两条时间戳相隔 2 秒，采样调度不够严格，未重复测量，不把算术均值冒充精确 CPU 时间积分。
   - 恢复记录：原生应用菜单成功正常退出缓存版 PID 33149／窗口 4902；随后 `computer.apps.open` 超时，未重试，之后观察到惰性布局版延迟启动，PID 3673／窗口 205。代理初见全速控制与页面自行变化时按安全规则暂停，未切自动、未改规则或退出应用；用户随后明确全速由本人操作并允许打断界面操作继续，旧的控制归属阻塞已解除。原始截图证据：`/var/folders/43/mw3_0fzj2tsc6qqsg87hrjx00000gn/T/omp-computer-15df0c273fc46521.png`。
   - Terra 独立截图复核指出：深色离屏图的侧栏未选中文字、品牌／底部状态文字呈黑色，图表刻度偏暗。该现象在本轮改动前的截图也存在，尚未用真实深色窗口区分业务缺陷与离屏假象，不顺手更改颜色。
   - `PanelState.absorb(_:)` 已改为仅在 `ControlStatus` 实际变化时发布；协议检查、真实转换、许可证和请求完成信号原样。完整 `sh Scripts/build-app.sh` 通过后，用户明确授权一次正常重启。旧 PID 3673／窗口 205 正常退出，新 PID 23891／窗口 1040 从本仓库 `.build/Halcyon.app` 启动，应用自行恢复已保存全速 7,800 / 7,800 RPM；未手动重选，未出现需要绕过的恢复提示。
   - 修后 CPU 预算仍未通过：窗口 2123×1102、应用采样 2 秒；每页只运行一次 top、首帧不计。传感器后五值 0.0／6.7／0.0／6.3／0.0%，算术均值 2.60%；同期整个 top 运行的进程累计 CPU 0.22 秒／墙钟 6.578 秒约 3.34%。性能后五值 4.4／4.3／25.9／13.3／17.8%，算术均值 13.14%；累计 CPU 0.77 秒／6.487 秒约 11.87%。累计口径包含首基线，不能冒充后五区间积分；性能有一次时间戳跨 2 秒且测量时系统内存压力警告，不能据此归因补丁退化。未按核数归一化伪造达标。
   - 新进程恢复证据：`/var/folders/43/mw3_0fzj2tsc6qqsg87hrjx00000gn/T/omp-computer-15df1144b4443ba1.png`；传感器／性能页面为同目录 `omp-computer-15df115d5d043ba3.png`、`omp-computer-15df1177a1043ba4.png`。新进程保持运行与用户控制状态。
   - 一次 2 秒性能页调用栈留在 `/tmp/halcyon-current-performance-sample.txt`：主线程 1536 样本中 1415 在 Mach 等待，显示刷新 46、布局 22。配对卡片重复测量和图表历史逐点映射仅是低样本量候选，未能证明足以解释超标，未据此新增缓存或削减采样／功能。该次采样不是完整 CPU 归因，也不能推翻前面的预算失败。
3. 图表纵轴范围随每个样本重算，线条可能跳一下。要改就让纵轴范围只在数据越出当前范围时才扩大、缓慢收回，不要逐帧动画。
4. 内存组成条（`MemoryComposition`，`PerformanceView.swift`）和电池电量条（`BatteryLevelGauge`，`BatteryPowerView.swift`）仍是 SwiftUI 画法，会随样本跳。按 `MeterBarLayerView` 的做法迁到 Core Animation。
5. 改色后只有设置页、侧栏、菜单栏面板即时刷新，其他页面切过去才更新。可接受，不必改。
6. 小组件不跟随自定义颜色（独立进程，读不到应用的 UserDefaults 域）。要做需走 app group，先问用户。
7. `AppearanceSection` 每行是「调色板图标按钮 + 系统取色井」，功能可用但偏粗糙。可改进方向：行内直接横排 13 个小色点（当前色加描边圈），末尾放取色井；不要再加别的控件。

## 三、审美规则（硬性）

用户明确在意观感。以下每条都能对照截图检查。

**颜色**
- 只用 `Theme` 里的颜色和 `Palette` 的角色色。不写任何 `Color(red:…)`、`.blue`、`.orange`、十六进制。需要新颜色先停下来问用户。
- 一屏里：中性色 + 该页模块色 + 状态色，仅此而已。天青 `Theme.accent` 只表示「可点」或「清晏正在控制」。
- 绿／黄／红只表示状态。正常值的**数字**用主文字色，不要把正常读数染成模块色或绿色（温度读数例外，它本来就跟温标走）。出现黄或红时，旁边必须有文字说明原因。
- 未知值（`—`）永远是次要灰，不染色、不画条、不当成 0。
- 不加装饰性渐变、光晕、彩色阴影、彩色边框。现有渐变只有三种：条的同色浅→深、趋势线下方 18%→0 的淡填充、温标。不新增第四种。

**层级与排版**
- 每张卡片只有一个主读数（大号细体等宽数字，用 `RollingReadout` / `Readout`）。其余都是说明（`.app(.caption)` 次要色）或次级数值。不要让两个数字一样大。
- 字号、字重只用现有的那几档，不新造。中文不加字距、不全大写、不用斜体。
- 文字左对齐，数字在行尾右对齐并用等宽数字。卡片内不居中排文字（圆环中心的读数除外）。
- 一行放不下就用 `ViewThatFits` 换成两行布局，不要缩字、不要截断数字；标签可以 `lineLimit(1)` 截断。

**间距与形状**
- 间距只用 `Theme.pagePadding / sectionSpacing / gridSpacing / cardPadding / rowSpacing`，或 4 的倍数。不出现 5、7、13 这种数。
- 圆角只用 `Theme.controlRadius`、`Theme.panelRadius` 和胶囊形。卡片一律 `.instrumentCard()`，不自己画背景和描边。
- 内容少就让卡片矮，不要为了对齐把卡片拉高留白；同一行的卡片底边对齐（参考 `EqualColumns`）。
- 不加分隔线来「整理」布局；先用间距分组，确实是列表才用 `SettingsDivider`。

**组件**
- 先找现成组件（`docs/DESIGN.md` 的组件表）。按钮只用那五种样式，每个表面至多一个 `PrimaryButtonStyle`。
- 不用 emoji。图标只用 SF Symbols，同一概念全应用用同一个符号（看 `SidebarPage.symbol` 和各 `CardHeader`）。
- 不新增徽标、标签、提示气泡、「新」角标之类的点缀。
- 拿不准怎么排时，照抄最接近的现有卡片：主读数 + 仪表看 `SensorsView.swift` 的 `TemperatureOverview`；读数 + 条 + 图表看 `PerformanceView.swift` 的 `GPUCard`；设置项看 `SettingsView.swift` 的 `SettingsCard` / `SettingsRow`。

**动效**
- 读数相关的运动只走 Core Animation，匀速、时长跟采样间隔走。不用弹簧、回弹、缩放、闪烁、脉冲来「强调」数值变化。
- 不用 `TimelineView`、`Timer`、`CADisplayLink`、`withAnimation` 驱动读数（165 Hz 屏上实测多 20% CPU，见 `ValueLayers.swift` 文件头）。
- 窗口隐藏（`surfaceIsActive` 为假）或「减少动态效果」打开时直接跳到终值。

**文案**
- 中文为源语言，短、具体、说人话；不用感叹号、不用「智能」「强大」这类词。品牌词 `Halcyon` 用 `Text(verbatim:)`。
- 每条新文案在 `Resources/Localization/en.lproj/Localizable.strings` 末尾补英文，跑 `sh Scripts/check-localization.sh`。

## 四、每次界面改动的验收流程

1. 改完跑 `swift build`，再跑 `sh Scripts/render-ui-snapshots.sh`（约 90 秒，输出到 `.build/ui-snapshots/`）。
2. **真的打开截图看**，至少看改动页的 `-light.png`、`-dark.png`、`-light-narrow.png`。逐条对照第三节。编译通过不等于好看。
3. 检查三件具体的事：有没有文字被截断或重叠；深色下有没有哪块颜色发灰或刺眼；760 宽下有没有挤成一团。
4. 对布局或配色有两种以上可行做法时，不要自己选：把两张截图给用户，让用户定。
5. 截图里侧栏选中行是一条纯黑、看不到文字，这是离屏渲染的假象，真机正常，**不要去「修」它**。

## 五、这个环境里的坑

- **编辑工具写入时会用 swift-format 重排整个文件**（`lsp.formatOnWrite`）。本轮没有逐行还原，`HistoryCharts.swift`、`ValueLayers.swift`、`Components.swift`、`LiveSeries.swift` 已是格式化后的样子。不要写脚本去「还原格式」：上一轮这么做清空过 16 个文件。要么接受重排，要么请用户关掉 `lsp.formatOnWrite`。
- formatter 会把 `private extension X {` 改写成成员级 `fileprivate`，偶尔产出 `} extension X {` 这种不能编译的结果。`FanControlView.swift` 第 160–190 行附近就中过招；编辑该文件后立刻编译确认。
- `Palette` 用 `OSAllocatedUnfairLock` 保护一份快照，`PaletteStore.shared`（`@MainActor`）是唯一写者，每次写入递增 `revision`。Core Animation 视图靠比较 `revision` 和外观变化来重新取色，新写的图层视图照 `GaugeBarView.recolor()` 做。
- 圆环用 `CAGradientLayer` 的 `.conic` 类型：它从 start→end 方向起**逆时针**展开，而圆弧是顺时针画的，所以色标要反向映射（见 `RingGaugeLayerView.recolor()` 的注释）。别改回去。
- `CAShapeLayer` 作遮罩时不走父层的 `isGeometryFlipped`，趋势线填充因此要手动上下镜像路径（`LiveSeriesCanvasView.drawPaths()`）。
- 硬件边界不变：不写 SMC、不点风扇模式、不装卸助手、不碰 `com.serein.fanfold.helper`。
