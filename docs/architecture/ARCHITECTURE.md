# 架构与运行时

清晏是 Swift Package 构建的原生 macOS 应用，提供主窗口与菜单栏面板。GUI 入口位于 `Sources/HalcyonApp/App/HalcyonEntry.swift`；`Resources/App/Info.plist` 声明菜单栏应用属性，GUI 启动时显示主窗口和 Dock 图标。隐藏、关闭或最小化主窗口不会结束菜单栏监测，Dock 图标或菜单栏面板可重新打开窗口。

## Target 职责与依赖

```text
CSMC → HalcyonPlatform → HalcyonCore → HalcyonUI → HalcyonApp
                 └────→ HalcyonHelper
```

- `HalcyonPlatform` 封装硬件与系统访问，包括 SMC、温度目录、电池、系统指标及风扇控制器。
- `HalcyonCore` 保存不依赖界面框架的应用逻辑，包括 `PanelState` 控制状态机、设置、状态词、总览布局、自动规则、遥测历史与长期归档、热保护策略与恢复日志、日常工具服务和格式化。
- `HalcyonUI` 提供共享设计系统、组件、图表、动效和无障碍桥接。
- 扩展按同一功能域分层：`HalcyonCore/Extensions` 保存扩展模型与运行状态，`HalcyonPlatform/Extensions` 负责普通权限的可执行进程协议，`HalcyonApp/Features/Extensions` 呈现扩展页与菜单栏面板摘要。
- `HalcyonApp` 负责应用生命周期、主窗口、各功能页面、菜单栏、快捷键、App Intents、小组件桥接与 Sparkle 更新。
- `HalcyonHelper` 是供风扇控制使用的 root LaunchDaemon；其协议与边界见[特权助手决策](decisions/0003-privileged-helper-boundary.md)及根目录 [SECURITY.md](../../SECURITY.md)。
- `CSMC` 提供 SMC、IOHID 温度与特权启动相关的 C/C++ 桥接。`Brand` 和 `IconRenderer` 是独立的共享库或维护者工具。
- `HalcyonWidget` 由脚本独立编译为扩展，通过 app group 读取应用写入的摘要。

target 职责、依赖限制和目录规范以[仓库结构与工程约定](REPOSITORY.md)为准。

## 运行时数据流

主窗口与菜单栏面板共用 `AppModel`，用于采样历史、设置、模块启用状态和状态词评估。平台层读取硬件与系统数据，Core 层整理应用状态，UI 层呈现；模块状态也决定对应页面是否可用。风扇控制由 `PanelState` 管理，并通过平台层的 XPC 客户端请求助手执行。

小组件读取应用共享摘要，不直接访问硬件。App Intents 与快捷指令由 `HalcyonApp` 集成；更新由 Sparkle 管理。系统热压力、温度与实际风扇 RPM 是不同数据；不可读的数值保持未知，不以零代替。

## 信任边界与权限分层

- 普通权限：采样、遥测、拂尘、日常工具、小组件和快捷指令均不使用风扇后台助手。拂尘和部分日常工具可使用 macOS 的可选隐私权限；权限列表只读取状态，不触发系统授权框，用户主动选择打开系统设置。
- 扩展进程：清晏直接运行用户信任的入口程序并交换 JSON 请求与结果；扩展以当前用户普通权限运行，**不是沙盒**。指纹只覆盖清单和入口文件，且扩展不经过或使用风扇后台助手；细节见[扩展安全边界](../../SECURITY.md#扩展运行边界)。
- 特权：`HalcyonHelper` 是唯一的特权进程，只处理风扇状态读取、恢复系统自动与设置固定风扇目标。应用经 XPC 协议发送这些固定操作，不接受任意命令或路径；安装与卸载由用户现场授权（`--install-helper`、`--uninstall-helper`）。决定见 [ADR 0003](decisions/0003-privileged-helper-boundary.md)，安全条件见 [SECURITY.md](../../SECURITY.md)。
- 高温辅助：主应用以普通权限运行，不经过特权助手。`ThermalAssistController` 根据固定芯片读数和 `ThermalAssistPolicy` 判断是否触发，将所选应用调为 `PRIO_DARWIN_BG`，不修改 nice 值；启用调暗时尝试用运行时加载的 `DisplayServices` 调整内置屏。关闭开关或折扇模块、读数失效或退出时尝试恢复，边界见 [SECURITY.md](../../SECURITY.md#高温辅助)。
- 恢复子进程：应用在修改前把恢复所需的状态写入 `~/Library/Application Support/Halcyon/Thermal Recovery/journal.json`。首次修改后，同一应用可执行文件以普通权限启动只做恢复的子进程，通过管道传递会话标识。管道关闭后，子进程取得文件锁并核对会话，只尝试恢复本次记录的调整；应用下次启动时也检查未完成的记录。该入口不调用风扇助手。

## 内存历史与长期归档

- 内存历史（`TelemetryHistory`，位于 `HalcyonCore/Telemetry/`）以环形缓冲保存采样，供图表、菜单栏与总览使用；退出应用即丢弃。
- 长期归档（`TelemetryArchive` actor，位于 `HalcyonCore/Telemetry/`）默认关闭；启用时汇总为分钟和小时桶，闭合的桶才写入 `~/Library/Application Support/Halcyon/TelemetryArchive/`。缺采样时不补造读数；查询最近约 24 小时使用分钟桶，更早使用小时桶，最多查询 365 天。归档循环覆盖，不会仅因过期自动移除文件；文件内容合计上限 16 MiB。
- 散热页按所选时间范围补入可用的归档点，避开内存样本覆盖的时间段。单个传感器原始读数不归档；关闭长期历史后停止读取和写入，已保存数据仍保留。
- 清除归档会把整个目录移入废纸篓；清除成功后该归档对象不再写入，需要新建实例才会重新开始。
- 主温度（`PrimaryTemperatureSource`，位于 `HalcyonPlatform/Sensors/`）只决定显示与归档使用的温度：芯片最高、CPU 平均、CPU 最高或全部部位最高。它是快照里的派生读数，不改写原始传感器值。

## 常用入口

从仓库根目录执行：

```sh
swift run Halcyon --diagnostics
swift run IconRenderer Resources/App/AppIcon.icns
sh Scripts/build/build-app.sh [debug|release]
swift test
```

`--diagnostics` 是非 GUI 只读诊断入口。签名、公证、发布和脚本细节见[构建与发布](../release/RELEASING.md)；界面规范见[设计系统](../product/DESIGN.md)。
