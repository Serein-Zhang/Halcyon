# 架构与运行时

清晏是 Swift Package 构建的原生 macOS 应用，提供主窗口与菜单栏面板。GUI 入口位于 `Sources/HalcyonApp/App/HalcyonEntry.swift`；`Resources/App/Info.plist` 声明菜单栏应用属性，GUI 启动时显示主窗口和 Dock 图标。隐藏、关闭或最小化主窗口不会结束菜单栏监测，Dock 图标或菜单栏面板可重新打开窗口。

## Target 职责与依赖

```text
CSMC → HalcyonPlatform → HalcyonCore → HalcyonUI → HalcyonApp
                 └────→ HalcyonHelper
```

- `HalcyonPlatform` 封装硬件与系统访问，包括 SMC、温度目录、电池、系统指标及风扇控制器。
- `HalcyonCore` 保存不依赖界面框架的应用逻辑，包括 `PanelState` 控制状态机、设置、状态词、总览布局、自动规则、遥测历史和格式化。
- `HalcyonUI` 提供共享设计系统、组件、图表、动效和无障碍桥接。
- `HalcyonApp` 负责应用生命周期、主窗口、各功能页面、菜单栏、快捷键、App Intents、小组件桥接与 Sparkle 更新。
- `HalcyonHelper` 是供风扇控制使用的 root LaunchDaemon；其协议与边界见[特权助手决策](decisions/0003-privileged-helper-boundary.md)及根目录 [SECURITY.md](../../SECURITY.md)。
- `CSMC` 提供 SMC、IOHID 温度与特权启动相关的 C/C++ 桥接。`Brand`、`LicenseCore`、`IconRenderer` 和 `LicenseTool` 是独立的共享库或维护者工具。
- `HalcyonWidget` 由脚本独立编译为扩展，通过 app group 读取应用写入的摘要。

target 职责、依赖限制和目录规范以[仓库结构与工程约定](REPOSITORY.md)为准。

## 运行时数据流

主窗口与菜单栏面板共用 `AppModel`，用于采样历史、设置、模块启用状态和状态词评估。平台层读取硬件与系统数据，Core 层整理应用状态，UI 层呈现；模块状态也决定对应页面是否可用。风扇控制由 `PanelState` 管理，并通过平台层的 XPC 客户端请求助手执行。

小组件读取应用共享摘要，不直接访问硬件。App Intents 与快捷指令由 `HalcyonApp` 集成；更新由 Sparkle 管理。系统热压力、温度与实际风扇 RPM 是不同数据；不可读的数值保持未知，不以零代替。

## 常用入口

从仓库根目录执行：

```sh
swift run Halcyon --diagnostics
swift run IconRenderer Resources/App/AppIcon.icns
sh Scripts/build/build-app.sh [debug|release]
swift test
```

`--diagnostics` 是非 GUI 只读诊断入口。签名、公证、发布和脚本细节见[构建与发布](../release/RELEASING.md)；界面规范见[设计系统](../product/DESIGN.md)。
