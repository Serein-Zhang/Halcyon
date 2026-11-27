# 开发与贡献

项目需要 macOS 13 或更高版本与 Swift 6 工具链；可用 Xcode 打开 `Package.swift`。先阅读 [工程边界](.omp/RULES.md) 和 [架构说明](docs/ARCHITECTURE.md)。仓库当前没有授予第三方使用或再分发权限的许可证；有意贡献或复用时请先与仓库所有者确认。

## 本地验证

```sh
swift test
sh -n Scripts/build-app.sh
sh Scripts/build-app.sh release
plutil -lint .build/Halcyon.app/Contents/Info.plist
codesign --verify --deep --strict .build/Halcyon.app
```

`sh Scripts/build-app.sh debug` 可构建调试包 `.build/Halcyon.app`，会覆盖该路径下的 bundle；默认优先使用可用的 Developer ID Application 身份，其余签名选择见[发布说明](docs/RELEASING.md)。需要强制 ad-hoc 时可设置 `HALCYON_SIGN_IDENTITY=-`。`swift run SereinFan --diagnostics` 和 `swift run SereinFan --smc-diagnostics` 是只读诊断，会读取本机硬件。需要检查菜单栏时运行 `open .build/Halcyon.app`。不要把真实机器的诊断输出、凭证或签名私钥提交到仓库。

CI 运行 Swift 测试、release 打包、plist 和签名校验，不启动 GUI、不申请管理员授权，也不写真实 SMC。单元测试通过不等于 GUI 或硬件控制通过。变更时针对受影响的解码、状态、事务和错误处理增加有意义的测试；报告实际运行的检查及未覆盖的行为。需要真实硬件写入、签发证书或发布时，遵循 `.omp/RULES.md` 的单独授权要求。

提交或 pull request 应说明问题、行为变化、验证方法和剩余风险。不要把未经验证的机型、读数或控制能力写成已支持；更新硬件相关逻辑时记录机型、系统版本、证据和恢复结果，移除敏感信息。引入第三方代码前记录固定版本、来源与许可证。

## 分支与集成

`main` 保存已通过自动化检查的集成版本，也是总览、应用外壳和共享文件的所在分支。各模块在自己的长期分支上推进，其余零散工作从最新 `main` 创建 `feat/…`、`fix/…` 或 `docs/…` 短期分支。所有分支都通过 pull request 合并，等待 CI 测试与打包检查通过。提交信息用简短前缀说明目的，例如 `fix: preserve unavailable sensor readings`。短期分支合并后删除，发布前更新变更记录。CI 也会在直接推送 `main` 后运行；仓库设置是否强制检查取决于 GitHub 账户提供的保护能力。

### 模块分支

|分支|负责范围|
|---|---|
|`main`|总览（`DashboardView`）、侧栏与模块开关（`AppModel`、`AppModules`、`MainWindowView`）、`AppDelegate`、设置、菜单栏面板与状态项、小组件桥、快捷指令、热键、许可证、更新、`Package.swift`、`Localizable.strings`|
|`module/performance`|`PerformanceView`；MistCore 的 `SystemMetricsSampler`、`CPUUsageSampler`、`SystemMetrics`|
|`module/sensors`|`SensorsView`、`SensorDetailView`、`SensorAlerts`；MistCore 的 `TemperatureSensorCatalog`、`SMCDiagnostics`；CSMC 的 `HIDTemperature.c`|
|`module/battery-power`|`BatteryPowerView`；MistCore 的 `BatteryReadings`|
|`module/fan-control`|`FanControlView`、`FanControlDraft`、`FanMode`、`BoostLevel`、`FixedRPMPreset`、`FanCurve*`、`AutomationRules*`、`PanelState`、`HelperInstallSheet`；MistCore 的风扇控制与助手部分；`SereinFanHelper/`|
|`module/space-lens`|空间透镜（新文件，替换「开发中」页）|
|`module/daily-tools`|日常工具（新文件，替换「开发中」页）|
|`ui/library`|共享界面组件：`Components`、`Theme`、`Motion`、`ValueLayers`、`HistoryCharts`、`HistoryCard`、`AccessibleDraftTextField`、`BrandGlyph`、`Sources/Brand/`|

- 模块分支只改自己范围内的文件和对应测试。需要改共享文件（上表 `main` 一行，以及 `HardwareMonitor`、`HardwareSnapshot` 等采样入口）时，先单独向 `main` 提 pull request，合并后再把 `main` 合进模块分支。
- 模块分支至少每周合并一次 `main`，冲突在模块分支上解决。有可用进展就合回 `main`，不必等整个模块完成；未完成的入口保持「开发中」页，或在「设置 › 模块」中默认关闭。
- 新文案追加到 `Localizable.strings` 末尾，合并前运行 `sh Scripts/check-localization.sh`。
- `module/fan-control` 涉及助手协议、SMC 写入或实机控制的改动，仍须遵守 `.omp/RULES.md` 的单独授权要求，并单独审查。

发布准备和本地包的限制见 [发布流程](docs/RELEASING.md)。安全问题按 [SECURITY.md](SECURITY.md) 私下报告。
