# 拆出 HalcyonCore 与 HalcyonUI

## Context

应用 target `SereinFan` 同时装着业务逻辑、共享界面组件和应用外壳，模块分支并行开发时没有编译期边界。本次把不依赖界面框架的逻辑拆成 `HalcyonCore`，共享界面组件拆成 `HalcyonUI`，依赖方向固定为 `MistCore` ← `HalcyonCore` ← `HalcyonUI` ← `SereinFan`；测试按 target 分到 `HalcyonCoreTests`、`HalcyonUITests`、`SereinFanTests`。用户可见行为、界面、文案、构建产物都不变。

工作流：从 `main` 开短期分支 `refactor/halcyon-core`，经 PR 和 CI 后 squash 合并、删除分支，再把还没有自己提交的 7 条模块分支快进到新的 `main`。这样做的理由：`CONTRIBUTING.md` 要求经 PR 与 CI 合并；`main` 没有分支保护，CI 约 2 分钟；7 条模块分支目前都指向 `main` 的 `582d5c3`，现在搬可以直接快进，没有冲突。

本会话的子代理一律用 GPT-6 Luna、Max 档、Fast（服务层级 priority）。只改本会话设置，不动全局配置。

## 执行方式

- 开工前（主会话）：
  - 写 `cfg://tier/subagent`，内容为 `priority`。只在本会话生效：不写 `…/save`，也不改其他配置键。
  - 每个 `task` 条目都传 `model: "openai-codex/gpt-6-luna:max"`，不传 `effort`（`task.agentModelOverrides` 为空，按次指定模型可用）。
  - 任务描述、上下文和回报都用简体中文，并要求子代理用中文思考和回复。
  - 派发时只传本文件路径 `local://halcyon-core-extraction-plan.md`、负责的步骤编号和独占文件，不复述内容。回报只写：已改文件、偏离计划之处及理由、未完成项，不贴源码。
- 子代理一律不提交、不推送。移动文件用 shell 内建 `mv`（先 `mkdir -p` 建目录），不用 `git mv`，这样 `commit` 命名空间能记录改动。
- 只有步骤 3、4 的代理可以运行 `swift build` 和 `swift test`。它们各是该阶段唯一的集成者：`.build` 有锁，编译错误又横跨多个文件，所以这两步不再拆分。步骤 2 的三个代理不构建、不测试、不格式化。
- 每个阶段结束后，主会话运行该阶段的检查，然后用 eval `commit` 提交：
  - `d = await commit.draft(); print(d)`。
  - 摘要中 Unrecorded 下的路径若都在 `Sources/`、`Tests/`、`Package.swift`、`Scripts/check-localization.sh`、`CONTRIBUTING.md` 范围内，用 `await d.take(<path>)` 选入；其余路径不选。
  - 最后 `await d.commit(<该步骤给出的提交信息>)`。

|步骤|代理|派发时机|独占文件|
|---|---|---|---|
|2a|SplitSources|与 2b、2c 同一次 `task` 调用|`Sources/SereinFan/`：StatusItems.swift、AppModules.swift、AppModel.swift，新建 StatusItemsRenderer.swift、SurfaceActivity.swift|
|2b|SplitTests|同上|`Tests/SereinFanTests/`：FormattingTests.swift、TelemetryHistoryTests.swift、StatusItemsTests.swift、AppModulesTests.swift，新建 ThemeComponentsTests.swift、MetricChartTests.swift、StatusItemsRendererTests.swift、AppModelTests.swift|
|2c|ScriptsDocs|同上|`Scripts/check-localization.sh`、`CONTRIBUTING.md`|
|3|ExtractCore|步骤 2 提交后|`Package.swift`、`Sources/HalcyonCore/**`、`Tests/HalcyonCoreTests/**`，以及 `Sources/SereinFan/**`、`Tests/SereinFanTests/**` 里的 import 行|
|4|ExtractUI|步骤 3 提交后|`Package.swift`、`Sources/HalcyonUI/**`、`Tests/HalcyonUITests/**`、`Sources/SereinFan/**` 里的 import 行，以及 `Sources/HalcyonCore/**` 里的 `package` 修饰|

## Approach

### 1. 建分支（主会话）

- 运行 `git switch main && git pull --ff-only`，并确认 `git status --porcelain` 为空。
- 运行 `git switch -c refactor/halcyon-core`。
- 基线是批准前在同一份代码上实测的结果，不重跑：
  - `swift test` 输出两行 `Test run with 151 tests …` 和 `Test run with 47 tests …`，合计 198 个，全部通过。
  - `sh Scripts/check-localization.sh` 输出 `Localization: 712 app, 11 widget, 22 intent, 6 shortcut English entries; 738 source keys matched; 0 missing, 0 unlocalized.`

### 2. 第一波：在原 target 内拆开混合文件（三个代理并行）

这一步不改 target，拆完后整个包仍应照常编译。

**2a SplitSources**
- `Sources/SereinFan/StatusItems.swift`：
  - 删除第 1 行 `import AppKit`。
  - 剪出从注释 `/// Produces a real multi-line template image rather than relying on NSStatusBarButton's single-line` 到 `enum StatusItemsRenderer` 结束 `}` 的整段（现 350–413 行），连同它前面的空行。
  - 把剪出的部分原样放进新文件 `Sources/SereinFan/StatusItemsRenderer.swift`，文件开头为 `import AppKit` 加一个空行。
  - 剩下的 `StatusItemsConfiguration`、`StatusItemsPresentation`、`StatusItemsText` 只用 Foundation 和 MistCore。
- `Sources/SereinFan/AppModules.swift`：删除 `var page: SidebarPage { … }`、`var title: String { page.title }`、`var symbol: String { page.symbol }`（现 12–24 行）及其后的空行，其余不动。
- `Sources/SereinFan/AppModel.swift`：
  - 在 `enum SidebarPage` 的结束 `}` 之后插入下面的扩展，前后各空一行。`AppModule` 会搬进核心，而 `SidebarPage` 留在应用，所以这几个属性跟着 `SidebarPage` 留在应用：
    ```swift
    extension AppModule {
        var page: SidebarPage {
            switch self {
            case .performance: .performance
            case .sensors: .sensors
            case .batteryPower: .batteryPower
            case .fanControl: .fanControl
            case .spaceLens: .spaceLens
            case .dailyTools: .dailyTools
            }
        }

        var title: String { page.title }
        var symbol: String { page.symbol }
    }
    ```
  - 删除 `private struct SurfaceIsActiveKey`（连同它前面的空行）。
  - 删除 `extension EnvironmentValues` 里的 `surfaceIsActive` 属性及其文档注释；`appActions` 保留。
- 新建 `Sources/SereinFan/SurfaceActivity.swift`。界面库的 Components、Motion、ValueLayers 都读这个环境值，所以它随界面库搬走：
  ```swift
  import SwiftUI

  private struct SurfaceIsActiveKey: EnvironmentKey {
      static var defaultValue: Bool { true }
  }

  extension EnvironmentValues {
      /// False while the hosting window or popover is hidden or fully covered; pauses decorative motion.
      var surfaceIsActive: Bool {
          get { self[SurfaceIsActiveKey.self] }
          set { self[SurfaceIsActiveKey.self] = newValue }
      }
  }
  ```

**2b SplitTests**（都在 `Tests/SereinFanTests/`）

测试代码原样剪切。测试之间留一个空行，新文件以换行结尾，被剪处不留连续空行。

- `FormattingTests.swift`：
  - 剪出以下 5 个测试（现 86–141 行）：`temperatureBandsAreOrdered`、`temperatureValueColorsFollowDisplayBands`、`temperatureRingStopsLandOnTheDisplayThresholds`、`sparklineFillDoesNotBridgeMissingSegments`、`fanScalePreservesUnknownAndClampsValidReadings`。
  - 放进新文件 `ThemeComponentsTests.swift`，文件头为：
    ```swift
    import Foundation
    import MistCore
    import SwiftUI
    import Testing

    @testable import SereinFan
    ```
- `TelemetryHistoryTests.swift`：
  - 剪出 `chartTicksFallOnWholeStepsAwayFromTheEdges`（现 163–172 行，含它内部的 `func date`）。
  - 放进新文件 `MetricChartTests.swift`，文件头为 `import Foundation`、`import Testing`、空行、`@testable import SereinFan`。
- `StatusItemsTests.swift`：
  - 剪出 `statusItemsRendererBuildsTemplateImagesForBothLayouts`（现 199–215 行），放进新文件 `StatusItemsRendererTests.swift`。
  - 新文件头为 `import AppKit`、`import Foundation`、`import MistCore`、`import Testing`、空行、`@testable import SereinFan`。
  - 在新文件的文件头之后，复制私有辅助 `statusLocale`、`statusSnapshot(…)`、`statusFan(_:_:)`（现 8–23 行）。原文件保留这些辅助，其他测试还在用。
  - 删除原文件的 `import AppKit`；只有渲染器测试用到 `NSImage` 和 `NSSize`。
- `AppModulesTests.swift`：
  - 剪出 `hidingTheSelectedModuleReturnsToOverview` 和 `changingAModuleUpdatesTheModelAndPersistsIt`（现 72–96 行，各带 `@Test @MainActor`）。
  - 放进新文件 `AppModelTests.swift`，文件头为 `import Foundation`、`import Testing`、空行、`@testable import SereinFan`。
  - 原文件的 import 不变；`SamplingGroups` 的断言仍需要 MistCore。

**2c ScriptsDocs**
- `Scripts/check-localization.sh`：在 `files = sorted((root / 'Sources/SereinFan').rglob('*.swift'))` 下面插入两行：
  ```python
  files += sorted((root / 'Sources/HalcyonCore').rglob('*.swift'))
  files += sorted((root / 'Sources/HalcyonUI').rglob('*.swift'))
  ```
- `CONTRIBUTING.md`「分支与集成」：
  1. 把 `` `feat/…`、`fix/…` 或 `docs/…` 短期分支 `` 改为 `` `feat/…`、`fix/…`、`refactor/…` 或 `docs/…` 短期分支 ``。
  2. 「模块分支」表整体替换为：

|分支|负责范围|
|---|---|
|`main`|应用外壳，即 `Sources/SereinFan/` 中不属于下列模块的文件：`AppDelegate`、`AppModel`、`MainWindowView`、`DashboardView`、`MenuBarPanel`、`StatusItemsView`、`StatusItemsRenderer`、`SettingsView`、`HelpView`、`OnboardingView`、`ProSections`、`ModulePlaceholderView`、`WidgetBridge`、`Hotkeys*`、`Updater`、`Fanfold`、`Intents/`；`Sources/HalcyonCore/` 的共享部分：`AppModules`、`Settings`、`StatusItems`、`TelemetryHistory`、`TelemetryCSV`、`Formatting`、`LicenseAccess`、`LicenseStorage`；以及 `Package.swift`、`Localizable.strings`|
|`module/performance`|`Sources/SereinFan/PerformanceView.swift`；MistCore 的 `SystemMetricsSampler`、`CPUUsageSampler`、`SystemMetrics`|
|`module/sensors`|`Sources/SereinFan/` 的 `SensorsView`、`SensorDetailView`；`Sources/HalcyonCore/SensorAlerts.swift`；MistCore 的 `TemperatureSensorCatalog`、`SMCDiagnostics`；CSMC 的 `HIDTemperature.c`|
|`module/battery-power`|`Sources/SereinFan/BatteryPowerView.swift`；MistCore 的 `BatteryReadings`|
|`module/fan-control`|`Sources/SereinFan/` 的 `FanControlView`、`FanCurveEditor`、`AutomationRulesSection`、`HelperInstallSheet`；`Sources/HalcyonCore/` 的 `PanelState`、`FanControlDraft`、`FanMode`、`BoostLevel`、`FixedRPMPreset`、`FanCurve`、`FanCurveGovernor`、`AutomationRules`、`AutomationRulesController`；MistCore 的风扇控制与助手部分；`SereinFanHelper/`|
|`module/space-lens`|空间透镜：页面放 `Sources/SereinFan/`，逻辑放 `Sources/HalcyonCore/`（新文件，替换「开发中」页）|
|`module/daily-tools`|日常工具：页面放 `Sources/SereinFan/`，逻辑放 `Sources/HalcyonCore/`（新文件，替换「开发中」页）|
|`ui/library`|`Sources/HalcyonUI/`（`Components`、`Theme`、`Motion`、`ValueLayers`、`HistoryCharts`、`AccessibleDraftTextField`、`BrandGlyph`、`SurfaceActivity`）、`Sources/SereinFan/HistoryCard.swift`、`Sources/Brand/`|

  3. 在表下列表的最前面加一条：`- 依赖方向固定为 MistCore ← HalcyonCore ← HalcyonUI ← SereinFan（写成代码样式）。HalcyonCore 不 import SwiftUI、AppKit、Charts、Carbon、AppIntents、WidgetKit 或 Sparkle；跨 target 使用的声明标 package，不用 public。测试放在对应 target 的目录：Tests/HalcyonCoreTests/、Tests/HalcyonUITests/、Tests/SereinFanTests/。`（模块名、关键字和路径都用反引号包起来。）

**主会话**：三个代理都返回后运行 `swift build --build-tests`，必须成功；失败时把错误交回对应文件的代理修正。成功后提交 `refactor: 拆开混合文件，为拆分 target 做准备`。

### 3. 拆出 HalcyonCore（ExtractCore，可构建）

- `Package.swift`：
  - 在 `.target(name: "LicenseCore"),` 之后加：
    ```swift
            // App logic without SwiftUI or AppKit: control state, curves, rules, settings, history and
            // formatting. HalcyonUI and the app use it; it imports neither.
            .target(name: "HalcyonCore", dependencies: ["MistCore", "LicenseCore"]),
    ```
  - `SereinFan` 的 dependencies 改为 `"HalcyonCore", "MistCore", "Brand", .product(name: "Sparkle", package: "Sparkle")`。移走 `LicenseAccess` 后，应用里已没有文件 import LicenseCore。
  - 在 `MistCoreTests` 之后加 `.testTarget(name: "HalcyonCoreTests", dependencies: ["HalcyonCore", "MistCore", "LicenseCore"]),`。
  - `SereinFanTests` 的 dependencies 改为 `["SereinFan", "HalcyonCore", "MistCore", "LicenseCore"]`。
- 先 `mkdir -p Sources/HalcyonCore Tests/HalcyonCoreTests`，再用 `mv` 移动：
  - 18 个源文件，从 `Sources/SereinFan/` 移到 `Sources/HalcyonCore/`：AppModules、AutomationRules、AutomationRulesController、BoostLevel、FanControlDraft、FanCurve、FanCurveGovernor、FanMode、FixedRPMPreset、Formatting、LicenseAccess、LicenseStorage、PanelState、SensorAlerts、Settings、StatusItems、TelemetryCSV、TelemetryHistory（均为 `.swift`）。批准前的引用分析确认，这 18 个文件不引用应用或界面中声明的任何类型。
  - 11 个测试文件，从 `Tests/SereinFanTests/` 移到 `Tests/HalcyonCoreTests/`：AppModulesTests、AutomationRulesTests、BoostLevelTests、FanCurveTests、FixedRPMPresetTests、FormattingTests、LicenseAccessTests、PanelStateTests、SensorFeaturesTests、StatusItemsTests、TelemetryHistoryTests。每个文件把 `@testable import SereinFan` 改为 `@testable import HalcyonCore`；FixedRPMPresetTests 原有的 `@testable import MistCore` 保留。
- 按字母序在现有 import 块中加 `import HalcyonCore`：
  - `Sources/SereinFan/` 的 22 个文件：AppDelegate、AppModel、AutomationRulesSection、BatteryPowerView、Components、DashboardView、FanControlView、FanCurveEditor、HelperInstallSheet、HistoryCard、HistoryCharts、MainWindowView、MenuBarPanel、OnboardingView、PerformanceView、ProSections、SensorDetailView、SensorsView、SettingsView、StatusItemsRenderer、StatusItemsView、WidgetBridge。
  - `WidgetBridge.swift` 的这行必须放在 `#if !FANFOLD_WIDGET` 块内、`import MistCore` 之前。`Scripts/build-widget.sh` 会用 `-D FANFOLD_WIDGET` 单独编译这个文件，小组件里没有 HalcyonCore。
  - 其他文件只在编译报 `cannot find 'X' in scope`、且 X 属于 HalcyonCore 时才加。
- `Tests/SereinFanTests/AppModelTests.swift` 和 `StatusItemsRendererTests.swift`：在 `@testable import SereinFan` 上一行加 `@testable import HalcyonCore`。
- `package` 预处理：给下列顶层声明加 `package`（它们被应用或界面代码直接引用）：
  - AppModules：`AppModule`、`SamplingPlan`
  - AutomationRules：`AutomationCondition`、`AutomationRule`、`AutomationRuleEditing`、`AutomationRuleTracker`
  - AutomationRulesController：`AutomationRulesController`、`AutomationSensor`
  - BoostLevel：`BoostLevel`、`FanTargetMath`
  - FanControlDraft：`FanControlDraft`
  - FanCurve：`FanCurve`、`FanCurveEditing`、`FanCurvePoint`
  - FanMode：`FanMode`
  - FixedRPMPreset：`FixedRPMPreset`、`FixedRPMPresetEditing`
  - Formatting：`DisplayFormat`、`TemperatureUnit`
  - LicenseAccess：`ProAccess`、`ProState`
  - PanelState：`ControlStatus`、`HelperAvailability`、`HelperReason`、`InstallRequest`、`LiveHelperInstaller`、`PanelState`
  - Settings：`AppSettings`、`ChartRange`、`HistoryLength`、`LaunchAtLoginController`、`SamplingInterval`、`SensorPreferences`、`SettingsKey`、`TemperatureAlertController`、`TemperatureAlertPolicy`
  - StatusItems：`StatusItemsConfiguration`、`StatusItemsPresentation`、`StatusItemsText`
  - TelemetryCSV：`TelemetryCSV`
  - TelemetryHistory：`SensorStatistics`、`SeriesPoint`、`TelemetryHistory`、`TelemetrySample`
- 按步骤 5 的规则依次编译到通过：`swift build --target HalcyonCore` → `swift build --product SereinFan` → `swift build --build-tests` → `swift test`。
- 验收（代理在回报里给出实际输出）：
  - `swift test` 每行 `Test run with N tests` 都是 passed，N 合计 198，没有 failed。
  - `rg -n '^\s*(@preconcurrency\s+)?import (SwiftUI|AppKit|Charts|Carbon|AppIntents|WidgetKit|Sparkle|UniformTypeIdentifiers)\b' Sources/HalcyonCore` 无输出。
  - `rg -n '^\s*public ' Sources/HalcyonCore` 无输出。
- 主会话：核对回报中的输出后，提交 `refactor: 拆出 HalcyonCore target`。

### 4. 拆出 HalcyonUI（ExtractUI，可构建）

- `Package.swift`：
  - 在 HalcyonCore target 之后加：
    ```swift
            // Shared SwiftUI and AppKit components and styles; depends on HalcyonCore, never on the app.
            .target(name: "HalcyonUI", dependencies: ["HalcyonCore", "MistCore", "Brand"]),
    ```
  - `SereinFan` 的 dependencies 改为 `"HalcyonCore", "HalcyonUI", "MistCore", "Brand", .product(name: "Sparkle", package: "Sparkle")`。
  - 在 HalcyonCoreTests 之后加 `.testTarget(name: "HalcyonUITests", dependencies: ["HalcyonUI", "MistCore"]),`。
- 先 `mkdir -p Sources/HalcyonUI Tests/HalcyonUITests`，再用 `mv` 移动：
  - 8 个源文件，从 `Sources/SereinFan/` 移到 `Sources/HalcyonUI/`：AccessibleDraftTextField、BrandGlyph、Components、HistoryCharts、Motion、Theme、ValueLayers、SurfaceActivity（均为 `.swift`）。Components 与 HistoryCharts 保留步骤 3 加的 `import HalcyonCore`。
  - `HistoryCard.swift` 留在应用：它读取 `AppModel` 和 `PanelState` 环境对象。
  - 4 个测试文件，从 `Tests/SereinFanTests/` 移到 `Tests/HalcyonUITests/`：AccessibleDraftTextFieldTests、MotionTests、ThemeComponentsTests、MetricChartTests。每个文件把 `@testable import SereinFan` 改为 `@testable import HalcyonUI`。
- 按字母序在 `Sources/SereinFan/` 的 20 个文件中加 `import HalcyonUI`：AppDelegate、AutomationRulesSection、BatteryPowerView、DashboardView、FanControlView、FanCurveEditor、HelpView、HelperInstallSheet、HistoryCard、HotkeysSection、MainWindowView、MenuBarPanel、ModulePlaceholderView、OnboardingView、PerformanceView、ProSections、SensorDetailView、SensorsView、SettingsView、StatusItemsView。其他文件只在编译要求时才加。
- `package` 预处理，给下列声明加 `package`：
  - 顶层类型：
    - AccessibleDraftTextField：`AccessibleDraftTextField`
    - BrandGlyph：`BrandGlyph`
    - Components：`CardHeader`、`FanGlyph`、`FanProgressBar`、`InfoPopoverButton`、`PageHeader`、`PressureLabel`、`Readout`、`RingGauge`、`ScaleBar`、`SectionHeader`、`Sparkline`、`StatusPill`
    - HistoryCharts：`MetricChart`
    - Motion：`CardButtonStyle`、`Motion`、`QuietButtonStyle`、`RowButtonStyle`、`SoftButtonStyle`
    - Theme：`TemperatureScale`、`Theme`
    - ValueLayers：`RollingReadout`
  - 扩展成员：`View.instrumentCard`（Components）、`View.motion`、`View.hoverHighlight`（Motion）、`Font.app`（Theme）、`NSFont.instrumentDigits`（ValueLayers）、`EnvironmentValues.surfaceIsActive`（SurfaceActivity）。
- 按步骤 5 的规则依次编译到通过：`swift build --target HalcyonUI` → `swift build --product SereinFan` → `swift build --build-tests` → `swift test`。
- 验收：
  - `swift test` 的 N 合计仍为 198，全部通过。
  - `ls Sources/HalcyonUI | wc -l` 为 8。
  - `rg -n '^\s*public ' Sources/HalcyonUI` 无输出。
- 主会话：提交 `refactor: 拆出 HalcyonUI target`。

### 5. 访问级别规则（步骤 3、4 共用）

- **只用 `package`**：不用 `public`、`open`、`@_spi`，不改动现有的 `private` 和 `fileprivate`。不改任何逻辑、命名或字符串字面量，不新增本计划之外的文件，不运行格式化。
- **`package` 的位置**：写在声明行上、所有 `@` 属性之后、其他修饰符之前，例如：
  - `@MainActor package final class`
  - `@Published package private(set) var`
  - `package static let`、`package init`、`package var body: some View`
  - 显式 `internal` 改为 `package`。
  - 枚举 case 不加修饰。
  - 扩展只给成员单独加，不写 `package extension`。
- **读取错误**：每次构建后运行 `swift build <参数> 2>&1 | grep -E ': (error|note): ' | sort -u | head -400`，按下面的规则逐类处理，然后重编，直到没有错误。
- **错误与处理方式**：
  - `cannot find 'X' in scope` 或 `cannot find type 'X' in scope`：X 在 HalcyonCore 或 HalcyonUI 中声明时，给它加 `package`；若是该文件缺少 import，就按字母序补上。
  - `'X' is inaccessible due to 'internal' protection level`：紧随其后的 `note: 'X' declared here` 给出声明位置（路径:行号），在那一行加 `package`。
  - 合成的逐一成员初始化器不可访问：在类型的存储属性之后写显式 `package init(…)`，标签、类型、顺序和默认值都与合成版本一致：
    - 参数包括所有存储 `var`，以及没有初始值的 `let`；有初始值的 `var` 以该值作为默认值。
    - `@Binding var x: T` 对应参数 `x: Binding<T>`，赋给 `_x`。
    - `@State var x: T = v` 对应参数 `x: T = v`，写成 `_x = State(initialValue: x)`。
    - 没有存储属性的类型写 `package init() {}`。
  - `must be declared package because it matches a requirement in public protocol …`，或 `must be as accessible as its enclosing type`：给该成员加 `package`。
  - `cannot be declared package because its … uses an internal type`：给被用到的那个类型加 `package`。
  - 改成 `package` 的结构体或枚举报 `does not conform to the 'Sendable' protocol`：所有存储属性都是 Sendable 时，在其一致性列表里加 `Sendable`；否则停下，在回报里说明。
  - 其他错误：做不改变行为的最小修正，并在回报里列出。

### 6. 合并与同步分支（主会话）

本分支上的提交全部完成、Verification 1–7 通过之后：

1. 运行 `git fetch origin`。若 `git merge-base --is-ancestor origin/main HEAD` 失败（`main` 有新提交），运行 `git merge origin/main`，再重跑 Verification 1–6。
2. 运行 `git push -u origin refactor/halcyon-core`。
3. 用 `gh pr create --base main --head refactor/halcyon-core --title "refactor: 拆出 HalcyonCore 与 HalcyonUI target" --body "<正文>"` 创建 PR。正文四节：
   - 问题：逻辑、界面组件和应用外壳同在一个 target，模块分支缺少编译期边界。
   - 行为变化：无用户可见变化；新增两个 target 和对应测试 target，跨 target 声明为 `package`。
   - 验证：Verification 1–7 的实际结果。
   - 剩余风险：CI 为 Swift 6.1，本机为 6.4，以 CI 为准。
4. 运行 `gh pr checks <编号> --watch --interval 15`，必须全部通过。
5. 依次运行 `git switch main`、`gh pr merge <编号> --squash --delete-branch`、`git pull --ff-only`。
6. 快进模块分支：
   ```sh
   git fetch origin --prune
   for b in module/performance module/sensors module/battery-power module/fan-control module/space-lens module/daily-tools ui/library; do
     if git merge-base --is-ancestor "origin/$b" origin/main; then
       git push origin "refs/remotes/origin/main:refs/heads/$b" && git branch -f "$b" origin/main
     else
       echo "跳过 $b：已有自己的提交"
     fi
   done
   git branch -vv
   ```
7. 确认合并后 `main` 的 CI 通过。新的 push 运行可能晚几秒才出现，所以按合并提交的 SHA 查找；60 秒内找不到就在报告里说明：
   ```sh
   sha=$(git rev-parse origin/main); id=
   for i in 1 2 3 4 5 6; do
     id=$(gh run list --branch main --limit 5 --json databaseId,headSha --jq ".[] | select(.headSha==\"$sha\") | .databaseId" | head -n 1)
     [ -n "$id" ] && break; sleep 10
   done
   [ -n "$id" ] && gh run watch "$id" --exit-status
   ```
8. 向用户报告：PR 链接、合并提交、各模块分支是否已快进，以及 Verification 的结果。

## Critical files & anchors

- `Package.swift`：`targets` 列表（约 19–50 行），以及新 target、测试 target 和依赖顺序。
- `Scripts/build-widget.sh` 119–122 行：用 `-D FANFOLD_WIDGET` 单独编译 `Sources/SereinFan/WidgetBridge.swift` 和小组件，因此 WidgetBridge 必须留在应用目录，`import HalcyonCore` 只能放在 `WidgetBridge.swift` 的 `#if !FANFOLD_WIDGET` 块内（约 46–49 行）。
- `Scripts/build-intents-metadata.sh` 37–51 行：只对 `Sources/SereinFan` 做类型检查，依赖 `-I "$MODULE_DIR"` 和 `-package-name halcyon` 找到 SwiftPM 产出的模块。不需要修改；`swift build --product SereinFan` 会先产出 HalcyonCore 和 HalcyonUI 的 swiftmodule。
- `Scripts/check-localization.sh` 275–276 行：扫描目录列表，漏掉新目录会让 `738 source keys matched` 变小。
- `Sources/SereinFan/AppModel.swift`：`SidebarPage`、`AppModule` 扩展和环境键的拆分点。

## Verification

工作目录为仓库根 `~/Developer/Halcyon`，位于 `refactor/halcyon-core` 分支，不需要额外环境变量。

1. 运行 `swift build --target HalcyonCore` 和 `swift build --target HalcyonUI`，都应成功。这证明核心和界面库可以脱离应用单独编译。
2. 运行 `swift package describe --type json | jq -c '.targets[] | select(.name|test("^(HalcyonCore|HalcyonUI|SereinFan)$")) | {name, target_dependencies}'`，应恰好输出这三行（顺序不限）：
   ```
   {"name":"HalcyonCore","target_dependencies":["MistCore","LicenseCore"]}
   {"name":"HalcyonUI","target_dependencies":["HalcyonCore","MistCore","Brand"]}
   {"name":"SereinFan","target_dependencies":["HalcyonCore","HalcyonUI","MistCore","Brand"]}
   ```
3. 边界检查：
   - `rg -n '^\s*(@preconcurrency\s+)?import (SwiftUI|AppKit|Charts|Carbon|AppIntents|WidgetKit|Sparkle|UniformTypeIdentifiers)\b' Sources/HalcyonCore` 无输出。
   - `rg -n '^\s*public ' Sources/HalcyonCore Sources/HalcyonUI` 无输出。
   - `ls Sources/HalcyonCore | wc -l` 为 18，`ls Sources/HalcyonUI | wc -l` 为 8。
4. 运行 `swift test`：每行 `Test run with N tests` 都是 passed，N 合计 198，与基线相同。
5. 运行 `sh Scripts/check-localization.sh`，输出应与基线逐字相同：`Localization: 712 app, 11 widget, 22 intent, 6 shortcut English entries; 738 source keys matched; 0 missing, 0 unlocalized.`
6. 运行 `sh Scripts/build-app.sh debug`，应成功，且 `test -f .build/Halcyon.app/Contents/Resources/Metadata.appintents/version.json && test -x .build/Halcyon.app/Contents/PlugIns/FanfoldWidget.appex/Contents/MacOS/FanfoldWidget` 返回 0。这一项覆盖意图元数据和小组件两个独立编译脚本。
7. 界面冒烟检查：用 eval 的 `computer`，后端为 `agent-desktop-quiet`；除「退出清晏」外不点击任何控件。
   - 先运行 `agent-desktop-quiet list-apps --app com.serein.halcyon`。
   - 若清晏正在运行：读取 `computer.window({ app: "Halcyon" })` 的 `ax({ maxDepth: 12 })`。必须有以「系统自动」或「System Auto」开头的静态文本，且没有授权或确认弹窗。满足时对「退出清晏」或「Quit Halcyon」按钮执行 `press()`。此时返回 `AxUnconfirmed` 属于预期（应用已退出），再用 `list-apps` 确认进程已不在。页脚不是系统自动时，跳过本项并在报告中说明。
   - 运行 `computer.apps.open("/Users/serein-zhang/Developer/Halcyon/.build/Halcyon.app")`，等 4 秒后对窗口截图。截图应显示：
     - 总览页和 4 张卡片：性能、传感器、风扇控制、电池与电源。
     - 侧栏分区：总览｜监测：性能、传感器、电池与电源｜工具：风扇控制、空间透镜、日常工具｜设置、帮助。
     - 页脚为系统自动。
   - 语言是中文还是英文取决于 `defaults read com.serein.halcyon AppleLanguages`。新实例保持运行。
8. 合并后：步骤 6 第 4 步的 PR checks 全部通过，第 7 步的 `main` CI 通过，`git branch -vv` 中未被跳过的模块分支与 `main` 指向同一提交。

## Assumptions & contingencies

- 范围包含 HalcyonUI（用户已选择）。热键（依赖 Carbon）、`WidgetBridge`（小组件单独编译）、`Intents/`（意图元数据脚本只扫应用目录）和 `HistoryCard`（读取应用的环境对象）都留在应用 target。
- PR 在 CI 通过后由执行者直接 squash 合并，不等人工审查：仓库没有审查要求，工作流已交由执行者决定。
- 写 `cfg://tier/subagent` 被拒绝或无人确认时，继续执行但不开 Fast，最后告诉用户。按次指定的 `openai-codex/gpt-6-luna:max` 被拒绝时，停下报告用户，不换其他模型。
- 步骤 1 时工作区不干净：停下报告用户，不 stash、不提交别人的改动。
- 步骤 3 或 4 的代理返回时编译仍未通过：主会话用 `write agent://<代理名>` 把剩余错误摘要交回一次；仍未通过就由主会话按步骤 5 的规则收尾。
- 步骤 6 合并 `origin/main` 时出现冲突：冲突文件已被本分支移动的，把 `main` 那边的改动搬到新路径上；改动意图不明确时停下报告用户。
- 某条模块分支已有自己的提交：不动它，在报告里列出，由该分支负责人把 `main` 合进去。
- CI 失败：用 `gh run view <id> --log-failed` 查看原因。代码问题在本分支修复、推送后重新等待检查；运行环境问题（runner 或下载失败）运行一次 `gh run rerun <id> --failed`。
