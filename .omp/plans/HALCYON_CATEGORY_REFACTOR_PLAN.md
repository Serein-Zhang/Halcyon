# 清晏分类重构：侧栏分区、总览分类卡片、模块开关

## Context

把从 SereinFan 迁移来的主窗口分类按清晏的产品结构重构，并同时完成“总览分类卡片”和“模块开关”。已定的结果：

- 侧栏分区：总览 ｜「监测」性能、传感器、电池与电源 ｜「工具」风扇控制、空间透镜、日常工具 ｜ 设置、帮助。改名：概览→总览，系统→性能，功耗与电池→电池与电源（Battery & Power）。风扇控制与传感器保持两个独立页面；本次只迁入总览原有内容，不改它们已有的控制与列表功能。
- 空间透镜、日常工具先放“开发中”说明页，不读取、不改动任何东西。
- 总览只留分类卡片：性能、传感器、风扇控制、电池与电源各一张（主数字 + 60 秒曲线，点击进入对应页；占位模块不出卡片）。温度仪表和主温度历史移到传感器页顶部；风扇大卡移到风扇控制页顶部，风扇转速历史放在该页底部；关键传感器由传感器页“收藏”承担；原功耗/CPU/电池磁贴和其余历史曲线删除（性能页、电池与电源页已有对应图表）。
- 模块开关：性能、传感器、电池与电源、风扇控制、空间透镜、日常工具都能在「设置 › 模块」关闭。关闭后从侧栏、总览、菜单栏面板、「视图」菜单隐藏，并停止只为它读取的数据；菜单栏显示项、提醒、以及风扇控制开启时的曲线和自动规则仍在用的数据照常读取。关闭风扇控制前先交回系统自动，交回未确认就保持开启；关闭期间不恢复旧模式、不评估自动规则，风扇热键忽略，设置风扇模式的快捷指令报错。

## 执行方式

- 第一波：在同一次 `task` 调用里并行派两个子代理。任务描述、上下文和回报一律用简体中文，并要求子代理用中文思考和回复。只传本文件路径 `local://halcyon-category-refactor-plan.md` 和各自负责的步骤编号，不复述内容：
  - 「导航与模块」：步骤 1–5、8、9；模型 `anthropic/claude-opus-5-5:high`（涉及风扇交回状态机）。
  - 「总览与迁移」：步骤 6–7；用 task 默认模型（不填 `model`）。
- 两个子代理实现期间都不运行构建、测试或格式化；只改下表中自己名下的文件。需要计划外的新文案时不改英文表，在回报里列出 `"中文 key" = "English";`，由整合者加入。
- 第二波：主会话执行步骤 10（合并文案、删除旧文案、全部验证）。

| 子代理 | 独占文件 |
|---|---|
| 导航与模块 | `Sources/SereinFan/`：AppModel.swift、MainWindowView.swift、AppDelegate.swift、Settings.swift、SettingsView.swift、MenuBarPanel.swift、StatusItems.swift、AutomationRulesController.swift、PanelState.swift、SensorAlerts.swift、WidgetBridge.swift、Fanfold.swift、SystemView.swift（改名 PerformanceView.swift）、PowerView.swift（改名 BatteryPowerView.swift）、新建 AppModules.swift、新建 ModulePlaceholderView.swift；`Sources/MistCore/`：HardwareSnapshot.swift、HardwareMonitor.swift、SystemMetricsSampler.swift、CPUUsageSampler.swift；`Resources/Localization/en.lproj/Localizable.strings`；测试：新建 `Tests/SereinFanTests/AppModulesTests.swift`，追加 `Tests/SereinFanTests/PanelStateTests.swift`、`Tests/SereinFanTests/SensorFeaturesTests.swift`、`Tests/MistCoreTests/SystemMetricsTests.swift` |
| 总览与迁移 | `Sources/SereinFan/`：DashboardView.swift、SensorsView.swift、FanControlView.swift、Components.swift、新建 HistoryCard.swift |

## 共享契约（导航与模块实现，总览与迁移照此编码）

```swift
// AppModel.swift
enum SidebarPage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview, performance, sensors, batteryPower, fanControl, spaceLens, dailyTools, settings, help
    var title: String      // 文案见步骤 1
    var symbol: String
    var module: AppModule? // overview、settings、help 为 nil
}
// AppModel（@MainActor final class）
@Published private(set) var enabledModules: Set<AppModule>
func isEnabled(_ module: AppModule) -> Bool
func isVisible(_ page: SidebarPage) -> Bool

// AppModules.swift
enum AppModule: String, CaseIterable, Identifiable, Hashable, Sendable {
    case performance, sensors, batteryPower, fanControl, spaceLens, dailyTools
}

// MistCore/HardwareSnapshot.swift
package enum FanReadings: Sendable { case unsupported, unavailable, fanless, available([FanReading]), notSampled }
```

`.sensors`、`.fanControl` 两个 case 名不变，现有跳转（`MenuBarPanel` 的关键传感器行与「更多…」、`AppDelegate` 的热键与安装请求）不用改。

## Approach

### 1. 侧栏分区、改名与占位页（导航与模块）

- `AppModel.swift`：`SidebarPage` 改为契约中的 9 个 case，顺序即 `allCases` 顺序：

| case | title（中文 key） | English | symbol |
|---|---|---|---|
| overview | 总览 | Overview | gauge.with.dots.needle.67percent |
| performance | 性能 | Performance | cpu |
| sensors | 传感器 | Sensors（已有） | thermometer.medium |
| batteryPower | 电池与电源 | Battery & Power | battery.100percent |
| fanControl | 风扇控制 | Fan Control（已有） | fanblades |
| spaceLens | 空间透镜 | Space Lens | internaldrive |
| dailyTools | 日常工具 | Everyday Tools | wrench.and.screwdriver |
| settings | 设置 | Settings（已有） | gearshape |
| help | 帮助 | Help（已有） | questionmark.circle |

  `module`：performance→.performance、sensors→.sensors、batteryPower→.batteryPower、fanControl→.fanControl、spaceLens→.spaceLens、dailyTools→.dailyTools，其余 nil。
- 同文件新增 `enum SidebarSection: CaseIterable, Identifiable { case home, monitoring, tools, app }`，`var id: Self`；`title: String?`：monitoring `String(localized: "监测")`、tools `String(localized: "工具")`、home 与 app 为 nil；`pages: [SidebarPage]`：home `[.overview]`，monitoring `[.performance, .sensors, .batteryPower]`，tools `[.fanControl, .spaceLens, .dailyTools]`，app `[.settings, .help]`。
- `MainWindowView.swift` 侧栏 `List` 内容改为 `ForEach(SidebarSection.allCases)`：`let pages = section.pages.filter(model.isVisible)`，为空则不出该段；有标题用 `Section { 行 } header: { Text(title) }`，无标题用 `Section { 行 }`。行沿用现有 `Label { Text(page.title).font(.app(.body)) } icon: { Image(systemName: page.symbol).symbolRenderingMode(.monochrome).foregroundStyle(.secondary) }.tag(page)`。
- `PageHost` 的 switch：`.overview` DashboardView、`.performance` PerformanceView、`.sensors` SensorsView、`.batteryPower` BatteryPowerView、`.fanControl` FanControlView、`.spaceLens` `ModulePlaceholderView(page: .spaceLens, summary: String(localized: <空间透镜说明>))`、`.dailyTools` `ModulePlaceholderView(page: .dailyTools, summary: String(localized: <日常工具说明>))`、`.settings` SettingsView、`.help` HelpView（说明原文见步骤 8）。
- 改名：`SystemView.swift` → `PerformanceView.swift`，`struct SystemView` → `PerformanceView`，`PageHeader` 标题 `"系统"` → `"性能"`；`PowerView.swift` → `BatteryPowerView.swift`，`struct PowerView` → `BatteryPowerView`，标题 `"功耗与电池"` → `"电池与电源"`。两文件内的 private 类型不改名。完成后 `rg -n '\bSystemView\b|\bPowerView\b' Sources Tests` 应无结果。
- 新建 `ModulePlaceholderView.swift`：`struct ModulePlaceholderView: View { let page: SidebarPage; let summary: String }`。`ScrollView { VStack(alignment: .leading, spacing: Theme.sectionSpacing) { … }.padding(Theme.pagePadding) }`，内容：`PageHeader(page.title, subtitle: String(localized: "开发中"))`；一张卡 `VStack(alignment: .leading, spacing: 12)` 含 `CardHeader(String(localized: "计划"), symbol: page.symbol)`、`Text(summary).font(.app(.callout)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)`、`Text("完成前这里不会读取或改动任何内容。").font(.app(.caption)).foregroundStyle(.secondary)`，卡片 `.padding(20).frame(maxWidth: .infinity, alignment: .leading).instrumentCard()`。不放任何按钮或开关。
- `AppDelegate.installMainMenu()` 的「视图」菜单：遍历 `SidebarPage.allCases.enumerated()`，跳过 `.settings`，快捷键用跳过后的序号 `"\(number + 1)"`（总览 ⌘1、性能 ⌘2、传感器 ⌘3、电池与电源 ⌘4、风扇控制 ⌘5、空间透镜 ⌘6、日常工具 ⌘7、帮助 ⌘8），`tag` 仍是 `allCases` 下标（`showPageFromMenu` 不变）。每项存进新属性 `private var viewMenuItems: [SidebarPage: NSMenuItem] = [:]`；新增 `private func updateViewMenu() { for (page, item) in viewMenuItems { item.isHidden = !model.isVisible(page) } }`，在 `installMainMenu()` 末尾调用一次。
- `AppDelegate.showMainWindow(_:)`：`if let page { model.selection = model.isVisible(page) ? page : .overview }`。

### 2. 模块设置（导航与模块）

- 新建 `AppModules.swift`：
  - `AppModule`（契约）加 `var id: Self { self }`、`var page: SidebarPage`（反向映射）、`var title: String { page.title }`、`var symbol: String { page.symbol }`、`var settingsDetail: String`（performance `"CPU、内存、GPU、磁盘与网络"`；sensors `"温度传感器列表、收藏与原始 SMC 键"`；batteryPower `"整机功耗、适配器与电池"`；fanControl `"风扇模式、预设、曲线与自动规则"`；spaceLens、dailyTools `"开发中"`，均用 `String(localized:)`）、`var samplingGroups: SamplingGroups`（performance `[.systemMetrics]`；sensors `[.auxiliarySensors]`；batteryPower `[.smcPower, .battery]`；fanControl `[.fans]`；spaceLens、dailyTools `[]`）。
  - `enum SamplingPlan { static func groups(modules: Set<AppModule>, settings: AppSettings, statusItems: StatusItemsConfiguration, fanControl: SamplingGroups) -> SamplingGroups }`：所有开启模块 `samplingGroups` 的并集；`modules` 含 `.fanControl` 时并上参数 `fanControl`；再并上 `statusItems.samplingGroups` 和 `settings.alertSamplingGroups`。
- `Settings.swift`：
  - `SettingsKey` 加 `static func moduleEnabled(_ module: AppModule) -> String { "halcyon.settings.module.\(module.rawValue).enabled" }`。
  - `AppSettings` 加 `var enabledModules: Set<AppModule> = Set(AppModule.allCases)`；`init(defaults:)` 里 `enabledModules = Set(AppModule.allCases.filter { defaults.object(forKey: SettingsKey.moduleEnabled($0)) as? Bool ?? true })`。缺省为开启，不要用 `bool(forKey:)`。
  - 加 `var alertSamplingGroups: SamplingGroups`：`fanAnomalyEnabled` 为真 → `.fans`；`sensorThresholds` 任一 key 以 `"hid:"` 开头 → `.auxiliarySensors`。高温提醒只用主温度（总会读取），不加组。
  - `var referencedSMCKeys` 改为 `func referencedSMCKeys(includingFavorites: Bool) -> Set<String>`：`includingFavorites` 为 false 时只取 `sensorThresholds` 中的 `smc:` 键。调用点只有 `AppDelegate` 两处（步骤 2 末条、步骤 3），测试未引用。
- `StatusItems.swift`：`StatusItemsConfiguration` 加 `var samplingGroups: SamplingGroups`，对 `items` 的 `kind` 穷举：`.temperature` 不加；`.sensor` 且 `sensorID` 以 `"hid:"` 开头 → `.auxiliarySensors`（`smc:` 已由 `referencedSMCKeys` 处理）；`.fastestFan`、`.fan` → `.fans`；`.systemPower` → `.smcPower`；`.battery` → `.battery`；`.cpu`、`.memory`、`.gpu`、`.networkDownload`、`.networkUpload` → `.systemMetrics`。
- `AppModel.swift`：
  - `@Published private(set) var enabledModules: Set<AppModule>`，`init(settings:)` 里赋 `settings.enabledModules`。
  - `func isEnabled(_ module: AppModule) -> Bool { enabledModules.contains(module) }`；`func isVisible(_ page: SidebarPage) -> Bool { page.module.map(isEnabled) ?? true }`。
  - `func applyModules(_ modules: Set<AppModule>)`：与当前相同则返回；赋值后若 `!isVisible(selection)` 则 `selection = .overview`。
  - `func setModuleEnabled(_ module: AppModule, _ enabled: Bool, defaults: UserDefaults = .standard)`：`defaults.set(enabled, forKey: SettingsKey.moduleEnabled(module))`，再 `applyModules` 当前集合插入或移除该模块后的结果。
- `AppDelegate.settingsDidChange()`：在现有 guard（约 211 行）之后，若 `updated.enabledModules != previous.enabledModules`：`model.applyModules(updated.enabledModules)`、`updateViewMenu()`、`restartSampling()`。现有重启条件里的 `updated.referencedSMCKeys != previous.referencedSMCKeys` 改为 `updated.referencedSMCKeys(includingFavorites: true) != previous.referencedSMCKeys(includingFavorites: true)`。
- `SettingsView.swift`：
  - 加 `@EnvironmentObject private var model: AppModel`、`@EnvironmentObject private var draft: FanControlDraft`、`@State private var moduleError: String?`。
  - `Form` 的第一个 `Section`（「显示」之前）为模块区：`ForEach(AppModule.allCases)` 每行 `Toggle(isOn: moduleBinding(module)) { VStack(alignment: .leading, spacing: 2) { Label(module.title, systemImage: module.symbol); Text(module.settingsDetail).font(.app(.caption)).foregroundStyle(.secondary) } }.disabled(module == .fanControl && state.isBusy)`。`moduleError` 非 nil 时在区内显示 `Label(moduleError, systemImage: "exclamationmark.triangle.fill").font(.app(.caption)).foregroundStyle(Theme.alarm)`。header `Text("模块")`；footer 为步骤 8 的模块说明，样式照搬现有 footer（caption、secondary、`.frame(maxWidth: .infinity, alignment: .leading)`）。
  - `moduleBinding(_:)`：get `model.isEnabled(module)`；set 时若 `module == .fanControl && !enabled`：`Task { if let reason = await state.prepareForModuleOff(presets: draft.presets) { moduleError = reason } else { moduleError = nil; model.setModuleEnabled(.fanControl, false) } }`；其余情况 `moduleError = nil; model.setModuleEnabled(module, enabled)`。
  - 「采样与历史」footer 换成步骤 8 的新句子。

### 3. 采样门控（导航与模块）

- `HardwareSnapshot.swift` 新增：
  ```swift
  /// 一次采样要读的硬件组。热压力、机型、主温度（Apple 芯片为 PMU die；Intel 为 TC0P）和被引用的 SMC 原始键总会读取。
  package struct SamplingGroups: OptionSet, Sendable, Hashable {
      package let rawValue: Int
      package init(rawValue: Int) { self.rawValue = rawValue }
      package static let fans = SamplingGroups(rawValue: 1 << 0)             // SMC F*
      package static let auxiliarySensors = SamplingGroups(rawValue: 1 << 1) // 非 die 的 IOHID 温度
      package static let smcPower = SamplingGroups(rawValue: 1 << 2)         // PSTR、PDTR
      package static let battery = SamplingGroups(rawValue: 1 << 3)          // AppleSmartBattery：电池与适配器
      package static let systemMetrics = SamplingGroups(rawValue: 1 << 4)    // CPU、内存、磁盘、网络、GPU
      package static let all: SamplingGroups = [.fans, .auxiliarySensors, .smcPower, .battery, .systemMetrics]
  }
  ```
  `FanReadings` 加 `case notSampled`，注释：本次采样按设置跳过了风扇读取，不是硬件不可用。
- `HardwareMonitor.swift`：
  - 签名改为 `snapshot(groups: SamplingGroups = .all, includeSMCSensors: Bool = false, smcSensorKeys: Set<String> = [])`。`fans = groups.contains(.fans) ? fanReadings() : .notSampled`；`hidTemperatures(includeAuxiliary: groups.contains(.auxiliarySensors))`；系统指标：新属性 `private var systemMetricsSampled = true`，含 `.systemMetrics` 时若 `!systemMetricsSampled` 先 `systemMetrics.resetBaselines()` 再 `sample()`，不含时 `system = nil`，最后 `systemMetricsSampled = groups.contains(.systemMetrics)`；`power: powerReadings(smc: groups.contains(.smcPower), battery: groups.contains(.battery))`；`cpuUsage: system?.cpuUsage`。默认 `.all` 让诊断（`Fanfold.swift`）和现有测试行为不变。
  - `hidTemperatures(includeAuxiliary:)`：读取条件改为 `hidServices[index].isPMUDie || (includeAuxiliary && (recheck || !hidDormant[index]))`；`recheck` 计算与 `hidSampleCount &+= 1` 不变；未读服务保持 `.nan`（由 `TemperatureSensorCatalog.hidSensors` 过滤），`hidDormant` 只在实际读取时更新。
  - `powerReadings(smc:battery:)`：`battery` 为 false 时不查 `AppleSmartBattery`（battery、adapter 为 nil）；`smc` 为 false 时不打开连接（两个瓦数为 nil）。
  - Intel 分支 `temperature()`：`connection?.read("TC0P")` 改为 `openConnection()?.read("TC0P")`，因为风扇和功耗都不读时没人打开 SMC 连接。
- `CPUUsageSampler.swift` 加 `mutating func reset() { previous = nil }`；`SystemMetricsSampler.swift` 加 `func resetBaselines() { cpu.reset(); previousDisk = nil; previousNetwork = nil }`，注释：停采后恢复时丢弃旧基线，首帧速率为 nil，不把停采期间的平均值当作当前值。
- `PanelState.swift` 加 `var curveSamplingGroups: SamplingGroups`（仿 `curveSMCKeys`：当前曲线 `mode.curveID` 对应曲线的 `sensorID` 以 `"hid:"` 开头时为 `[.auxiliarySensors]`，否则 `[]`）。
- `AutomationRulesController.swift` 加 `func samplingGroups(curves: [FanCurve]) -> SamplingGroups`，仿 `referencedSMCKeys` 遍历 `configuration.activeRules`：对 `rule.condition` 穷举，`.cpu` → `.systemMetrics`，`.externalPower`、`.battery` → `.battery`，`.temperature(sensorID, _, _)` 以 `"hid:"` 开头 → `.auxiliarySensors`；收集 `rule.action.curveID` 与 `engine.baseline?.curveID`，`curves` 中这些 ID 的曲线任一 `sensorID` 以 `"hid:"` 开头 → `.auxiliarySensors`。
- `AppDelegate.swift`：`Sampler.read` 加参数 `groups: SamplingGroups` 并传给 `monitor.snapshot(groups:includeSMCSensors:smcSensorKeys:)`。`restartSampling()` 循环里的读取改为：
  ```swift
  let fanControl = model.isEnabled(.fanControl)
  let groups = SamplingPlan.groups(
      modules: model.enabledModules, settings: settings, statusItems: statusItems,
      fanControl: automationRules.samplingGroups(curves: state.curves).union(state.curveSamplingGroups))
  let snapshot = await sampler.read(
      groups: groups, includeSMCSensors: model.wantsRawSensors,
      smcSensorKeys: settings.referencedSMCKeys(includingFavorites: model.isEnabled(.sensors))
          .union(statusItems.referencedSMCKeys)
          .union(fanControl ? state.curveSMCKeys.union(automationRules.referencedSMCKeys) : []))
  ```
- 其余对 `FanReadings` 的穷举 switch 补 `.notSampled`（`rg -n 'case \.fanless' Sources` 逐一核对）：`MenuBarPanel.fans` 并入 `nil` 分支（“等待读取”）；`StatusItems.swift` 约 218 行并入 `.unavailable, .unsupported, .none`；`WidgetBridge.publish` 映射为 `fans = []`、`fanState = .unavailable`（小组件显示“—”）；`PanelState.updateControlSupport` 并入 `.unsupported, .unavailable` 的 `return`；`Fanfold.swift` 诊断 `case .notSampled: print("Fans: not sampled")`；`FanAnomalyPolicy.evaluate`（`SensorAlerts.swift`）的 switch 里 `.notSampled` 并入 `.fanless`（不产生异常；空的 active 会清掉 `began` 与 `notified`，未采样那一帧之后重新计时，绝不能并入 `.unavailable, .unsupported`，否则会把“没读”当成“读不到”误报）。`FanControlView` 和迁移后的 `FanColumn` 由步骤 7 处理。`GetFanSpeedsIntent` 已用 `guard case .available`，未采样时抛现有的 `fansUnavailable`，不改。

### 4. 关闭风扇控制（导航与模块）

- `PanelState.swift` 新增：
  ```swift
  /// 风扇控制模块关闭时调用。正在控制时先作为用户操作交回系统自动；交回未确认（状态不是
  /// .automatic 或 .fallback）时返回原因，模块应保持开启。随后不联系助手：放弃启动恢复，并把
  /// 记住的模式改为系统自动，以后重新开启模块时不会恢复旧的手动模式。
  func prepareForModuleOff(presets: [FixedRPMPreset]) async -> String? {
      if status.isFanfoldControlling {
          await select(.automatic, presets: presets)
          switch status {
          case .automatic, .fallback: break
          default: return message ?? status.detail(presets: presets, curves: curves)
          }
      }
      resumed = true
      if mode != .automatic { remember(.automatic) }
      return nil
  }
  ```
  依据：`change(to: .automatic)` 在助手不是 `.ready`/`.notInstalled` 时只设 `message` 就返回，状态仍是控制中，所以这里会返回原因。
- `AppDelegate.restartSampling()`：把现有从 `if case .trial = access.state …` 到 `await automationRules.evaluate(…)` 的一段（约 187–198 行）包进 `if model.isEnabled(.fanControl) { …原顺序不变… } else { … }`，else 分支：
  ```swift
  // 关闭期间清晏不持有风扇；交回未确认时让助手状态继续更新，下一次采样重试。
  if state.status.isFanfoldControlling { await state.refresh(presets: draft.presets) }
  _ = await state.prepareForModuleOff(presets: draft.presets)
  ```
  `widgetBridge.publish(…)` 和 `updateStatusItem()` 两个分支后都照常执行。

### 5. 隐藏入口（导航与模块）

- `MenuBarPanel`：`temperature` 卡始终显示（主温度与热压力属于总会读取的数据）；`keySensors` 卡只在 `model.isEnabled(.sensors)` 时显示；`fans` 卡和 `QuickControl` 卡只在 `model.isEnabled(.fanControl)` 时显示；MiniStat 行逐格判断：系统功耗与电池要 `.batteryPower`，CPU 占用要 `.performance`；只在两个可见格之间放 `Divider().frame(height: 30)`；一格都没有时整行连同卡片背景都不显示。
- `MainWindowView.SidebarFooter`：加 `@EnvironmentObject private var model: AppModel`；风扇状态两行和「切回自动」按钮只在 `model.isEnabled(.fanControl)` 时显示；「退出清晏」始终显示。
- `AppDelegate.performHotkey`：`.automatic, .fullSpeed, .toggleLastMode` 分支开头加 `guard model.isEnabled(.fanControl) else { return }`；`.togglePanel` 不受影响。
- `AppDelegate` 的 `IntentSelectionFailure` 加 `case fanControlDisabled`，`errorDescription` 为 `String(localized: "风扇控制已在清晏设置中关闭。")`；`selectMode` 第一行加 `guard model.isEnabled(.fanControl) else { throw IntentSelectionFailure.fanControlDisabled }`。
- 菜单栏状态项不随模块隐藏，它们的数据由采样计划继续读取。

### 6. 总览分类卡片（总览与迁移）

`DashboardView.swift`：
- 删除 `SystemReadouts`、`HistorySection`、`KeySensorsGrid`，以及删除后无调用的 `KeySensorSelection.points(id:history:since:)` 和不再使用的属性（`preferences`、`historyLength`、`chartRange` 等）。`TemperatureOverview` 移到 SensorsView.swift，`FanColumn`、`FanOverview` 移到 FanControlView.swift（步骤 7）。保留 `ControlBanner`、`FanStateCard`、`KeySensorItem`、`KeySensorSelection.items`（面板和其他页在用）。
- `Components.swift` 删除 `StatCard`（唯一调用者是被删的 `SystemReadouts`）。
- `DashboardView.body`：`ScrollView` 里 `VStack(alignment: .leading, spacing: Theme.sectionSpacing)`：
  1. `PageHeader(String(localized: "总览"), subtitle: subtitle(snapshot)) { PressureLabel(pressure: snapshot?.pressure) }`（`subtitle` 不变）。
  2. `if model.isEnabled(.fanControl), state.status != .automatic { ControlBanner().transition(.opacity) }`。
  3. 卡片网格 `LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], alignment: .leading, spacing: 12)`，顺序为性能、传感器、风扇控制、电池与电源，每张只在 `model.isEnabled(对应模块)` 时出现。四个都关闭时改为 `FanStateCard(symbol: "square.grid.2x2", title: String(localized: "没有开启的模块"), detail: String(localized: "可在「设置 › 模块」中开启。"))`。
  外层保留 `.padding(Theme.pagePadding)`，`.motion(Motion.page, value:)` 的 value 改为 `model.isEnabled(.fanControl) && state.status != .automatic`。加 `@EnvironmentObject private var draft: FanControlDraft`。
- 新增 private `struct CategoryCard: View`，参数 `page: SidebarPage, tint: Color, value: String, unit: String?, valueColor: Color = .primary, caption: String, points: [SeriesPoint], domain: ClosedRange<Date>, minimumSpan: Double, help: String? = nil`，需要 `@EnvironmentObject private var model: AppModel`。外层 `Button { model.selection = page } label: { … }.buttonStyle(CardButtonStyle())`；label 为 `VStack(alignment: .leading, spacing: 10)`：`CardHeader(page.title, symbol: page.symbol, tint: tint) { Image(systemName: "chevron.right") }`；`RollingReadout(text: value, font: .instrumentDigits(size: 30, weight: .light), color: NSColor(valueColor), unit: value == DisplayFormat.unavailable ? nil : unit, unitFont: .instrumentDigits(size: 13, weight: .regular))`；`Text(verbatim: caption).font(.app(.caption)).foregroundStyle(.secondary).lineLimit(1)`；`Sparkline(points: points, domain: domain, tint: tint, minimumSpan: minimumSpan).frame(height: 28)`；整体 `.padding(16).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading).contentShape(Rectangle())`。按钮加 `.help(help ?? "")`、`.accessibilityLabel(Text(verbatim: page.title))`、`.accessibilityValue(Text(verbatim: <value、unit、caption 用 ", " 连接>))`、`.accessibilityHint("打开「\(page.title)」")`。
- 曲线窗口：`let end = history.latest?.date ?? Date()`，`domain = end.addingTimeInterval(-60)...end`，`samples = history.samples(since: domain.lowerBound)`，`gap = max(history.intervalSeconds * 3, 6)`，`points = TelemetryHistory.series(samples, maximumGap: gap, value: …)`。
- 四张卡（`celsius` 取法同原 `TemperatureOverview`：主温度有限才用；`power = snapshot?.power`）：

| 卡 | tint | 主数字 / 单位 | 说明文字 | 曲线 value / minimumSpan |
|---|---|---|---|---|
| 性能 `.performance` | `Theme.cpu` | `DisplayFormat.percentValue(snapshot?.cpuUsage)` / `"%"` | `cpuUsage` 与 `snapshot?.system?.cpuCoreUsage?.count`（>0）都有时 `String(localized: "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核")`，否则 `String(localized: "整机 CPU 占用")` | `\.cpuUsage` / 0.1 |
| 传感器 `.sensors` | `TemperatureScale.valueColor(celsius)`，主数字同色 | `DisplayFormat.temperatureValue(celsius, unit: unit)` / `unit.symbol` | `String(localized: "会话最低 \(DisplayFormat.temperature(stats?.minimum, unit: unit)) · 最高 \(DisplayFormat.temperature(stats?.maximum, unit: unit))")`，`stats = history.temperatureStatistics` | `\.temperature` / 3 |
| 风扇控制 `.fanControl` | `Theme.fanColor(0)` | `.available` 时各风扇有限 `rpm` 的最大值 `DisplayFormat.rpmValue(…)`，否则 `DisplayFormat.unavailable` / `"RPM"`；help `String(localized: "主数字为转速最高的风扇的实际转速。")` | `.available(fans)` 且非空：`String(localized: "\(state.status.title(presets: draft.presets, curves: state.curves)) · \(fans.count) 台风扇")`；`.fanless` `"此机型没有风扇"`；`.unsupported` `"不支持风扇监测"`；`.unavailable`、`.notSampled`、空列表 `"风扇读数不可用"`；nil `"正在读取风扇"`（后四个都是已有 key） | `{ $0.fanRPM.values.max() }` / 400 |
| 电池与电源 `.batteryPower` | `Theme.battery` | 有 `power?.battery?.chargePercent` 时 `DisplayFormat.percentValue(percent / 100)` / `"%"`；否则 `DisplayFormat.wattsValue(power?.systemWatts)` / `"W"` | 有电池：`String(localized: "整机功耗 \(DisplayFormat.watts(power?.systemWatts))")`；无电池：`String(localized: "适配器输入 \(DisplayFormat.watts(power?.adapterInputWatts))")` | 有电池 `\.batteryPercent`，无电池 `\.systemWatts` / 5 |

### 7. 迁移到传感器页与风扇控制页（总览与迁移）

- 新建 `HistoryCard.swift`：`struct HistoryCard: View { enum Metric { case temperature, fanSpeed }; let metric: Metric }`。环境取 `model`（`history`）与 `state`（风扇 ID），`@AppStorage` 取 `SettingsKey.temperatureUnit`、`SettingsKey.historyLength`、`SettingsKey.chartRange`（默认值同原 DashboardView：`AppSettings.standard.temperatureUnit`、`AppSettings.standard.historyLength`、`ChartRange.fifteenMinutes`）。外框照搬原 `HistorySection`：`CardHeader(String(localized: "历史"), symbol: "chart.xyaxis.line") { Picker("时间范围", selection: $range) {…}.pickerStyle(.segmented).labelsHidden().fixedSize() }`，`range.rawValue > historyLength.rawValue` 时的说明句「历史长度设置为 \(historyLength.title)，图表最多显示这么长。」，`.padding(20).instrumentCard()`。只画一个 `MetricChart`：`.temperature` 照搬原「温度」图（线「主温度」、`TemperatureScale.valueColor(history.latest?.temperature)`、按 `unit` 换算、minimumSpan 摄氏 6 / 华氏 10、height 120）；`.fanSpeed` 照搬原「风扇转速」图（`state.snapshot?.fanList` 每台风扇一条线「风扇 \(id + 1)」、`Theme.fanColor(id)`、id 1 用虚线 `[4, 3]`、minimumSpan 400、floor 0、height 120）。降采样 `maximumCount: 240`，与原实现一致。
- `SensorsView.swift`：粘贴 private `TemperatureOverview`（原样）；在 `PageHeader` 之后依次插入 `TemperatureOverview(snapshot: state.snapshot, statistics: history.temperatureStatistics, history: history, unit: unit)` 和 `HistoryCard(metric: .temperature)`，其余内容不动。
- `FanControlView.swift`：粘贴 private `FanColumn`、`FanOverview`。`FanColumn` 的 `.available(let fans) where !fans.isEmpty` 分支改为 `LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: Theme.rowSpacing)], alignment: .leading, spacing: Theme.rowSpacing) { ForEach(fans) { FanOverview(fan: $0) } }`，`nil` 分支改为 `case .notSampled, nil:`，其余原样。在 `PageHeader` 之后插入 `FanColumn(snapshot: snapshot)`，在 `ControlFooter()` 之前插入 `HistoryCard(metric: .fanSpeed)`；`subtitle(_:)` 的 `.unsupported, .unavailable` 分支加 `.notSampled`。

### 8. 本地化（导航与模块写入；整合者删除旧 key）

在 `Resources/Localization/en.lproj/Localizable.strings` 末尾追加以下行（这些 key 现在都不存在；总览与迁移用到的也由导航与模块写入）：

```
"总览" = "Overview";
"性能" = "Performance";
"电池与电源" = "Battery & Power";
"空间透镜" = "Space Lens";
"日常工具" = "Everyday Tools";
"监测" = "Monitoring";
"工具" = "Tools";
"开发中" = "In development";
"计划" = "Planned";
"完成前这里不会读取或改动任何内容。" = "Until it is finished, this page reads and changes nothing.";
"扫描所选磁盘或文件夹，用矩形树图展示占用并可逐层查看；删除一律移入废纸篓，系统保护目录只读显示。" = "Scans a disk or folder and shows what uses the space as a treemap you can drill into. Deletions always go to the Trash, and protected system folders are shown read-only.";
"保持唤醒（可定时）、临时隐藏桌面图标、显示或隐藏隐藏文件；每个工具都有到期时间或一键恢复，清晏退出时恢复原状。" = "Keep Awake with an optional timer, temporarily hide desktop icons, and show or hide hidden files. Every tool expires or can be undone in one click, and everything is restored when Halcyon quits.";
"模块" = "Modules";
"CPU、内存、GPU、磁盘与网络" = "CPU, memory, GPU, disk and network";
"温度传感器列表、收藏与原始 SMC 键" = "Temperature sensor list, favorites and raw SMC keys";
"整机功耗、适配器与电池" = "System power, adapter and battery";
"风扇模式、预设、曲线与自动规则" = "Fan modes, presets, curves and automation rules";
"关闭的模块会从侧栏、总览、菜单栏面板和「视图」菜单中隐藏，并停止只为它读取的数据；菜单栏显示项、提醒、风扇曲线和自动规则仍在使用的数据照常读取。关闭风扇控制前会先把风扇交回系统自动，之后风扇快捷键和设置风扇模式的快捷指令不再生效。" = "Turned-off modules are hidden from the sidebar, Overview, the menu bar panel and the View menu, and data read only for them is no longer sampled. Data still used by menu bar items, alerts, fan curves or automation rules keeps being read. Turning off Fan Control first returns the fans to System Auto; after that, fan keyboard shortcuts and Shortcuts actions that set the fan mode no longer work.";
"风扇控制已在清晏设置中关闭。" = "Fan Control is turned off in Halcyon settings.";
"应用内历史与统计保存在内存中，退出后清除；小组件共享容器可能保留最近的读数摘要。原始 SMC 温度键只在打开「传感器」页时全部读取；菜单栏、提醒、风扇曲线和自动规则引用的键，以及传感器模块开启时收藏的键会持续读取。" = "In-app history and statistics are kept in memory and cleared on quit; the widget’s shared container may retain a summary of recent readings. All raw SMC temperature keys are read only while the Sensors page is open. Keys used by the menu bar, alerts, fan curves or automation rules, and by favorites while the Sensors module is on, are read continuously.";
"打开「%@」" = "Opens %@";
"约等于 %@ 个核心满载 · 共 %lld 核" = "About %@ cores fully busy · %lld cores";
"整机 CPU 占用" = "Whole-machine CPU usage";
"会话最低 %@ · 最高 %@" = "Session low %@ · high %@";
"%@ · %lld 台风扇" = "%@ · %lld fans";
"整机功耗 %@" = "System power %@";
"适配器输入 %@" = "Adapter input %@";
"没有开启的模块" = "No modules are turned on";
"可在「设置 › 模块」中开启。" = "Turn them on in Settings › Modules.";
"主数字为转速最高的风扇的实际转速。" = "The main number is the actual speed of the fastest fan.";
```

源码字面量必须与上面的中文 key 逐字一致（插值位置对应 `%@`/`%lld`）。

### 9. 测试（导航与模块）

- 新建 `Tests/SereinFanTests/AppModulesTests.swift`（`import Foundation`、`import MistCore`、`import Testing`、`@testable import SereinFan`；defaults 用 `UserDefaults(suiteName: "halcyon.tests.modules.\(UUID().uuidString)")` + `defer removePersistentDomain`）：
  - 模块默认全开、单独持久化：空 defaults → `AppSettings(defaults:).enabledModules == Set(AppModule.allCases)`；写入 `false` 到 `SettingsKey.moduleEnabled(.performance)` → 结果只少 `.performance`。
  - 采样计划（`StatusItemsConfiguration(items: [])` 记为 `none`，`AppSettings()` 记为 `plain`）：`groups(modules: [], plain, none, fanControl: [])` 为 `[]`；全部模块为 `[.systemMetrics, .auxiliarySensors, .smcPower, .battery, .fans]`；`modules: []` 但状态项含 `.init(kind: .cpu)` → `[.systemMetrics]`；`modules: []`、`fanControl: [.battery]` → `[]`；`modules: [.fanControl]`、`fanControl: [.battery]` → `[.fans, .battery]`；`modules: []`、`fanAnomalyEnabled = true` 且 `sensorThresholds = ["hid:NAND CH0": 70]` → `[.fans, .auxiliarySensors]`。
  - `@MainActor`：`AppModel(settings: AppSettings())`，`selection = .performance`，`applyModules(Set(AppModule.allCases).subtracting([.performance]))` 后 `selection == .overview`。
- 追加到 `PanelStateTests.swift`（复用文件内 `FakeHelperClient`、`FakeInstaller`、`makeState`、`scratchDefaults`、`persistedMode`；请求断言按文件内现有写法）：
  - 正在控制时关闭：`FakeInstaller(.installed)`，`checkHelper()`，`select(.boost(.full), presets: [])` 后确认 `status.isFanfoldControlling`；`prepareForModuleOff(presets: [])` 返回 nil，`status == .automatic`，`persistedMode(defaults) == .automatic`，最后一个助手请求是 `.automatic`。
  - 交回失败保持开启：同样进入控制后 `await client.setFailing(true)`，`prepareForModuleOff` 返回非 nil。
  - 放弃启动恢复：makeState 之前把 `JSONEncoder().encode(FanMode.boost(.full))` 写进 `SettingsKey.lastMode`；`FakeInstaller(.installed)`、`checkHelper()`；`prepareForModuleOff` 返回 nil，`state.mode == .automatic`，`persistedMode(defaults) == .automatic`；随后 `resumeAtLaunch(presets: [])` 不产生任何 `.fixed` 请求。
- 追加到 `SensorFeaturesTests.swift`：`FanAnomalyPolicy`，`interval: 5`，时间从参考日 0 秒起：0 秒 `.unavailable`、5 秒 `.notSampled`、10–35 秒每 5 秒 `.unavailable` 都返回空；40 秒 `.unavailable` 返回 `[.unavailable(nil)]`（未采样那一帧重新开始 30 秒计时，不连着算）。
- 追加到 `Tests/MistCoreTests/SystemMetricsTests.swift`：`var sampler = CPUUsageSampler()`，`_ = sampler.sample()`，`sampler.reset()`，`#expect(sampler.sample().total == nil)`。

### 10. 整合（主会话）

1. 两个子代理都返回后，把回报中的额外文案加入英文表。
2. 删除旧文案：对下列每项，`rg -nF '<源码片段>' Sources` 无结果时，从 `Resources/Localization/en.lproj/Localizable.strings` 删除对应行：

| 表中 key | 源码片段 |
|---|---|
| 概览 | `"概览"` |
| 系统 | `"系统"` |
| 功耗与电池 | `"功耗与电池"` |
| 全部核心 · 自上次采样以来 | `全部核心 · 自上次采样以来` |
| 各分组最高温度 | `各分组最高温度` |
| 已收藏 %lld 个 | `"已收藏 \(` |
| 最低 %@ · 最高 %@ | `"最低 \(` |
| 当前 %@，会话最低 %@，最高 %@ | `，会话最低 \(` |
| SMC PDTR · 外接电源输入功率 | `SMC PDTR · 外接电源输入功率` |
| 电池健康 | `"电池健康"` |
| 适配器输入 | `"适配器输入"` |
| 原「采样与历史」footer（含“原始 SMC 温度键仅在传感器页读取”） | `仅在传感器页读取` |

3. 运行“Verification”全部步骤；失败时只修复对应文件并重跑失败的那一步。

## Critical files & anchors

- `Sources/SereinFan/AppDelegate.swift`：`restartSampling()`（约 169–206，采样计划与风扇分支）、`settingsDidChange()`（208–228）、`installMainMenu()`（258–329，「视图」菜单）、`performHotkey`（370–404）、`IntentSelectionFailure`（477）。
- `Sources/MistCore/HardwareMonitor.swift`：`snapshot`（44–57）、`hidTemperatures`（61–83）、`powerReadings`（122–140）、Intel `temperature()`（180–194）。
- `Sources/SereinFan/PanelState.swift`：`change(to:)` 的 `.automatic` 分支（约 449–464，助手不可达时不改状态）、`resumeAtLaunch`（367）、`updateControlSupport`（649）、`remember`（662）。
- `Sources/SereinFan/DashboardView.swift`：被拆分组件的来源（`TemperatureOverview` 93–183、`FanColumn` 185–214、`FanOverview` 239–305、`HistorySection` 373–463）。
- `Tests/SereinFanTests/PanelStateTests.swift`：`FakeHelperClient`、`makeState`、`persistedMode` 夹具（1–109）。

## Verification

工作目录为仓库根 `~/Developer/Halcyon`，不需要额外环境变量。

1. `swift test`：全部通过，包括步骤 9 的新测试（`FanReadings`、`AppSettings`、`PanelState` 的改动波及多个测试文件，所以跑一次完整测试）。
2. `sh Scripts/check-localization.sh`：输出以 `0 missing, 0 unlocalized.` 结尾。
3. `rg -n '\bSystemView\b|\bPowerView\b|StatCard|SystemReadouts|HistorySection|KeySensorsGrid' Sources Tests` 无结果。
4. `sh Scripts/build-app.sh debug` 生成 `.build/Halcyon.app`。
5. 界面验收（按仓库 AGENTS.md「菜单栏应用自动化」和全局桌面规则，后端 `agent-desktop-quiet`）：
   - 先查 `list-apps --app com.serein.halcyon`。已有实例时确认侧栏页脚是“系统自动/System Auto”且没有授权或确认表面，再用「退出清晏」正常退出；页脚不是系统自动就停止界面验收并报告，不退出、不切换。然后 `open .build/Halcyon.app`。
   - 主窗口截图：侧栏依次为 Overview ｜ Monitoring：Performance、Sensors、Battery & Power ｜ Tools：Fan Control、Space Lens、Everyday Tools ｜ Settings、Help（中文界面为对应中文）。
   - 总览只有 4 张分类卡；点 Performance 卡进入性能页；传感器页顶部是温度仪表和“历史”卡；风扇控制页顶部是风扇卡、底部是“历史”卡；Space Lens、Everyday Tools 页只有标题、“开发中”和说明，没有按钮。
   - 设置 › 模块：关闭“性能” → 侧栏、总览卡片和「视图」菜单里都没有 Performance，菜单栏面板没有 CPU 格；重新打开后都恢复。对“电池与电源”做同样检查。
   - 禁止：点击风扇模式控件、「应用」「安装…」「更新…」「重新安装…」「卸载…」，以及在界面里切换“风扇控制”模块开关（这条路径由步骤 9 的 PanelState 测试覆盖）。

## Assumptions & contingencies

- 英文名：Overview、Monitoring、Tools、Performance、Battery & Power、Space Lens、Everyday Tools。
- 总览卡片顺序为性能、传感器、风扇控制、电池与电源（对应产品文档的“性能、散热、电池”），曲线窗口 60 秒。
- 小组件不算“仍在使用数据的功能”：对应模块关闭后，小组件里那项显示“—”。
- 菜单栏面板的主温度区块与热压力始终显示；菜单栏显示项不随模块隐藏。
- 风扇控制关闭时，风扇热键静默忽略；设置页的热键区不隐藏。
- 「视图」菜单快捷键固定编号（总览 ⌘1 … 帮助 ⌘8），关闭模块不重新编号。
- 整合时如出现契约不一致的编译错误，以“共享契约”一节为准修改不符合的一方，不改契约。
