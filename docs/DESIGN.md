# 清晏 · 界面设计

清晏是常驻菜单栏的系统工具：用户来看「我的 Mac 现在怎么样」，偶尔动手（风扇、提醒、设置）。界面应安静、准确、现代，有自己的样子，但不靠装饰抢戏。本文件是界面层的约定；数值口径与安全边界仍以 `AGENTS.md`、`.omp/RULES.md` 为准。

## 视觉语言：墨与天青

- **中性色**：系统窗口背景上叠一层很淡的天青色顶光（`PageBackdrop`），卡片是从上方受光的面板：浅色有柔和投影，深色有顶边高光（`instrumentCard()`）。
- **强调色**：天青 `Theme.accent`（文字、选中、链接、焦点）与 `Theme.accentFill`（白字按钮底）。整个应用用 `.tint(Theme.accent)`，不再用系统强调色。强调色只表示「可操作」或「清晏正在控制」，不表示数值高低。
- **模块色**：每个页面有一个色（`SidebarPage.tint`）：总览天青、性能紫、传感器橙、电池绿、风扇蓝、空间靛、工具粉、设置与帮助墨灰。它用于页头图标块、卡片徽标和曲线；侧栏恢复灰色 SF Symbols 与普通文字，不使用彩色图标块。
- **用户配色**：模块色与状态色由用户在「设置 ▸ 颜色」中选择（`PaletteRole`，`Sources/HalcyonUI/Palette.swift`）。每行只显示当前颜色圆点与下拉箭头，弹层提供系统预设、自定义颜色和单项恢复默认；自定义通过系统颜色面板连续更新，不外露紧凑取色井。`Theme.cpu`、`Theme.warning` 等都是从调色板读取的计算属性，不要缓存到 `static let` 或全局 `let`；只有 `PaletteStore` 写入。主窗口模块页面在切换时重建，菜单栏面板包在 `PaletteScope` 中；设置页可见时需要实时更新的视图自行 `@ObservedObject` 调色板。侧栏单色符号不跟随模块配色。
- **温度与状态**：温度仪表默认用细的单色圆弧表示当前显示分档，中心数字使用系统文字色，未知显示次要灰色「—」。渐变和分段仍可选，尊重既有温标与用户选择的正常／偏高／严重颜色。80／95 °C 是显示阈值，不是硬件上限；系统热压力独立由 `PressureLabel` 表达。负载类数值仍走 `LoadScale`。
- **字**：页标题 26 pt 粗体；卡片标题 `.app(.headline)` 半粗；主读数用 `RollingReadout` / `Readout`（等宽数字，30 pt 以上用细体）；说明用 `.app(.caption)` 次要色。中文不加字距，不全大写。

## 组件（`Sources/HalcyonUI`）

| 组件 | 用途 |
| --- | --- |
| `PageHeader(title, subtitle:, symbol:, tint:) { trailing }` | 每个主窗口页面顶部；`symbol`/`tint` 传 `SidebarPage.symbol`/`.tint` |
| `IconTile(symbol, tint:, size:)` | 页头等模块入口的实心图标块（页头 40）；侧栏不用 |
| `SymbolBadge(symbol, tint:)` | 卡片内的模块徽标；`CardHeader` 已内置 |
| `CardHeader(title, symbol:, tint:) { trailing }` | 卡片标题行 |
| `.instrumentCard(selected:highlighted:tint:)` | 卡片表面；内边距用 `Theme.cardPadding` |
| `StatusPill(title:, color:)` | 一两个词的状态（圆点 + 淡色底） |
| `MeterBar(fraction:, tint:, height:)` | 0–1 填充条，替代 `ProgressView` |
| `SegmentedChoice(title, options:, selection:)` | 少量互斥选项，滑块动画；辅助功能仍是原生分段控件（单选组） |
| `ScaleBar`、`FanProgressBar`、`RingGauge`、`Sparkline`、`MetricChart` | 仪表与曲线，保持「未知不画」 |

## 按钮层级

每个表面至多一个主按钮。

1. `PrimaryButtonStyle()`：表面存在的理由（应用、保存、安装、完成）。白字天青底；悬停变亮、按下变暗并微缩；禁用为灰底灰字。替代 `.borderedProminent`。
2. `SoftButtonStyle(tint:)`：次要操作（编辑、添加、切回自动）。静止时就有浅底，一眼可辨是按钮；带 `tint` 时取该色。
3. `QuietButtonStyle(isLink:)`：工具栏式图标、行内文字操作、退出；`isLink: true` 是天青文字链接并显示手形。
4. `CardButtonStyle(selected:tint:)`：整张卡片可点（打开模块、选择模式）。悬停微微上浮、边缘取模块色；按下回落；选中天青描边。
5. `RowButtonStyle`：列表行。

破坏性操作（删除、卸载）用 `SoftButtonStyle(tint: Theme.alarm)` 或系统确认对话框，绝不用主按钮样式。原生 `Toggle`、`Stepper`、`TextField`、`Form` 在设置类表单中保留，它们随 `.tint` 取天青。

## 交互状态

- 每个可点元素都有：静止可辨、悬停（填充或描边变化，150 ms）、按下（下沉 0.97–0.99，弹回）、禁用（降低不透明度且不响应悬停）、键盘焦点（系统焦点环，不去掉）。
- 状态变化（控制模式、热压力）用 `.motion(Motion.status, value:, moves: false)` 交叉淡入；展开用 `Motion.disclosure`；页面切换 `Motion.page`。读数逐样本变化在 Core Animation 中完成（`ValueLayers.swift`、`LiveSeries.swift`），不要用 SwiftUI 动画或逐帧定时器驱动读数：条、圆环和标记在约 0.9 个采样间隔（`readingInterval`）内线性滑到新值；图表与趋势线比最新样本晚一个采样间隔显示，每个样本触发一次线性滚动，使时间轴连续移动。
- 「减少动态效果」打开时不位移、不缩放，颜色与淡入仍可。窗口隐藏时 `surfaceIsActive` 为假，不跑任何动画。
- `RollingReadout` 的字形布局按文字、字体和单位缓存；取色变化不重算尺寸，读数宽高不变不使整页布局失效。
- 输入以最新意图为准：选择不等动画结束；进行中的请求用 `disabled` 或进度表示，而不是吞掉点击。

## 布局

- 页面：`ScrollView` → `VStack(spacing: Theme.sectionSpacing)` → `.padding(Theme.pagePadding)`；首块永远是 `PageHeader`。
- 卡片网格间距 `Theme.gridSpacing`；卡片内边距 `Theme.cardPadding`。卡片之间用大小与密度区分主次，不要所有卡片同重。少量内容时收拢布局，不拉高空卡片。
- 总览温度卡用圆环说明「现在多少」，一对等宽读数说明「本次会话的范围」，曲线只表示近一分钟；系统热压力始终独立显示。模块摘要的主数、单位与曲线必须取自同一个指标。
- 菜单面板的功耗、CPU 和电池共用一个读数带，而非三张小卡。每项仍可独立点击；空间不足时改排，不截断数字。详细图表的刻度文字用次要文字色，网格线用淡色，不让辅助线与刻度同等醒目。
- 传感器的会话范围、die 均值和近期变化共享一组对齐基线，不逐项加底板。电池页用一个主电量读数，时间、功率、电压、电流作次级信息。风扇卡明确区分实测转速、控制器目标和硬件范围，不在同一标尺混用两种百分比。帮助页用安静的编号索引，问题文字优先于图标。
- 本轮参考 Serein‑UI 的 `dashboard / restrained`：以静止画面即可读清的状态、范围和下一步操作建立层级，不模拟网页玻璃效果或增加常驻动效。原生控件、SF Symbols、用户偏好及减少动态效果沿用 macOS 语义。
- 侧栏保留原生 `List` 选择、键盘导航与 `.tag(page)`，文字使用 `.app(.body)`、符号使用次要灰；未选中行悬停以 `Motion.hover` 过渡中性底色，选中行保留原生选中底，不增加缩放或位移。
- 设置板块可分别展开／收起。通用默认展开，其余默认收起；展开状态使用稳定标识持久化，不依赖本地化标题，也不改变板块中的设置值。标题与箭头共用可键盘操作的按钮，辅助功能读出展开状态，尾随状态／操作保持独立。
- 主窗口最小 760×520，侧栏 190–260。按 760 与 1100 宽各检查一次。

## 文案与本地化

中文为源语言。新文案写 `String(localized: "中文")` / `Text("中文")`，英文追加到 `Resources/Localization/en.lproj/Localizable.strings` 末尾；`sh Scripts/check-localization.sh` 必须通过。品牌词 `Halcyon` 用 `Text(verbatim:)`。

## 验收

- `sh Scripts/render-ui-snapshots.sh` 离屏渲染所有页面（浅色、深色、首屏与全长）和菜单栏面板到 `.build/ui-snapshots/`，不启动应用、不触碰硬件。
- 可用 `HALCYON_UI_SNAPSHOT_PAGES=overview,sensors,settings` 限定本轮受影响页面，缺省仍渲染全部页面；另输出两种尺寸的温度边界图与设置全部展开的宽／窄版，所有折叠偏好只写入测试隔离 suite。
- 离屏渲染证明静态构图；悬停、按下与动画需在真实窗口中验收，遵守 `.omp/AGENTS.md` 的桌面协作与只读规则（不点风扇模式、「应用」、安装或更新助手）。
