# 界面工作交接（2026-11-27）

写给接手界面工作的代理。先读 `docs/DESIGN.md`，再读本文件。本文件里的「审美规则」是硬性约束，不是建议：拿不准时照规则做，不要自由发挥。

## 一、现状

全部改动已在提交 `a53eb42`（工作区干净）。`swift build`、`swift test`（125 + 47 + 15 项）、`sh Scripts/check-localization.sh` 通过；`sh Scripts/render-ui-snapshots.sh` 的离屏截图已人工看过。

已完成：

- **用户配色**（`Sources/HalcyonUI/Palette.swift`，设置卡片 `Sources/SereinFan/AppearanceSection.swift`）：14 个 `PaletteRole` 可单独设色，存于 `halcyon.appearance.*`。`Theme.cpu`、`Theme.warning` 等是读调色板的计算属性，**不要**缓存进 `static let` 或全局 `let`。`Theme.heat` 已改名 `Theme.warning`。
- **温度渐变**（`TemperatureScale.stops` / `valueColor`，`Theme.swift`）：默认绿→黄→红，可切回分段。
- **按负载着色**（`LoadScale`，`Theme.swift`）：读数用 `LoadScale.status(...)`（正常时返回 nil，保持主文字色），条用 `LoadScale.color(..., base: 模块色)`。
- **平滑动画**（`ValueLayers.swift`、`LiveSeries.swift`、`HistoryCharts.swift`）：条、圆环、标记在约 0.9 个采样间隔内线性滑动；图表与趋势线晚一个采样间隔显示并连续滚动。全部走 Core Animation。

## 二、没验证的和已知问题（按优先级）

1. **`sh Scripts/build-app.sh` 失败，所以没有任何真机验证。** 报错在 `Scripts/build-intents-metadata.sh` 单独编译快捷指令文件时：`Sources/SereinFan/Intents/IntentBridge.swift:8` 找不到 `HardwareSnapshot`（文件已 `import MistCore`，该类型是 `package` 访问级别）。[推测] 脚本传给 `swiftc` 的 `-package-name halcyon` 与 SwiftPM 构建模块时用的包名不一致，或模块目录不对。这个问题早于本轮改动。先修它，否则下面都无法验收。
2. **真机验收**（修好 1 之后，遵守 `.omp/AGENTS.md` 的只读规则，不点风扇模式）：
   - 图表滚动是否连续，样本到达瞬间有没有回跳或闪一下；
   - 主窗口打开时自身 CPU < 2%（`docs/PRODUCT.md` 的预算），超了就是缺陷；
   - 设置里拖动取色器时颜色是否实时变化；
   - 温度圆环在渐变与分段两种样式下，起点绿、终点红。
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
