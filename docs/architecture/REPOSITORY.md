# 仓库结构与工程约定

可视化版本：[XMind 仓库逻辑导图](https://app.xmind.com/share/JOI1sE8Q)（与本文件同步维护）。
本文件定义清晏 · Halcyon 仓库的目标结构：目录怎么分、每个 target 负责什么、依赖只能朝哪个方向、名字怎么起、分支与发布怎么走、哪些标识永远不改。新增文件或调整结构时以本文件为准；与之冲突的旧文档按本文件更新。

## 1. 顶层布局

| 路径 | 内容 | 规则 |
|---|---|---|
| `Package.swift` / `Package.resolved` | SwiftPM 清单与锁定版本 | 唯一构建入口；第三方依赖固定精确版本，来源与许可证记在 `docs/release/RELEASING.md` |
| `Makefile` | 常用任务入口：`build`、`test`、`check`、`app`、`bench`、`clean` | 只调用 `Scripts/` 与 `swift`，不另写逻辑 |
| `Sources/<Target>/` | 每个 SwiftPM target 一个目录；target 内按功能域分子目录 | 见第 2、3 节 |
| `Tests/<Target>Tests/` | 与被测 target 一一对应，子目录镜像源码 | C++ 采样器测试是独立 harness，见第 6 节 |
| `Resources/App/` | 应用 `Info.plist`、`Halcyon.entitlements`、`AppIcon.icns`、`Localization/<lang>.lproj/` | 由 `Scripts/build/build-app.sh` 拷入应用包 |
| `Resources/Widget/` | 小组件 `Info.plist`、entitlements、各语言 strings | 由 `Scripts/build/build-widget.sh` 使用 |
| `Scripts/build/` | `build-app.sh`、`build-widget.sh`、`build-intents-metadata.sh` | 本地与 CI 打包 |
| `Scripts/check/` | `check-localization.sh`、`run-csmc-tests.sh` | 只读检查，CI 必跑 |
| `Scripts/release/` | `make-release.sh`、`asc.py` | 签名、公证、发布；需单独授权 |
| `Scripts/bench/` | `build-sampling-benchmark.sh`、`benchmark-sampling.swift` | 性能测量，不进 CI |
| `Scripts/dev/` | `render-ui-snapshots.sh` 等开发辅助 | 不进 CI |
| `docs/` | 产品、架构、开发、发布文档；入口 `docs/README.md` | 见第 7 节 |
| 根目录文档 | `README.md`、`CONTRIBUTING.md`、`CHANGELOG.md`、`SECURITY.md`、`PRIVACY.md`、`AGENTS.md` | 只放面向所有读者的入口文档 |
| `.github/` | CI、Issue/PR 模板、dependabot | CI 运行第 6 节的全部门禁 |
| `.omp/` | OMP 项目配置、规则、项目代理、执行计划 | `plans/` 只放进行中的计划，完成后移入 `plans/archive/` |
| `artifacts/`、`.build/` | 本地截图、验收证据、构建产物 | 不入库（`.gitignore`） |

## 2. Target 与分层

```
CSMC ─▶ HalcyonPlatform ─▶ HalcyonCore ─▶ HalcyonUI ─▶ HalcyonApp
                │                                   ▲
                └──────────▶ HalcyonHelper          │
Brand ──────────────────────────────────────────────┘ (HalcyonUI、IconRenderer)
LicenseCore ─▶ HalcyonCore、LicenseTool
```

| Target | 类型 | 职责 | 允许依赖 |
|---|---|---|---|
| `CSMC` | C/C++ 库 | SMC、IOHID 温度、特权启动的 C 桥接；SMC 采样器缓存 | 系统框架 |
| `HalcyonPlatform`（原 `MistCore`） | 库 | 硬件与系统访问：SMC 连接、传感器目录、电池、系统指标、风扇控制器、助手 XPC 协议与客户端、助手安装 | `CSMC` |
| `HalcyonCore` | 库 | 无界面框架的应用逻辑：模块注册、设置、状态词、总览布局、风扇控制状态机与曲线/规则、提醒、状态项文本、遥测历史、许可证访问、格式化 | `HalcyonPlatform`、`LicenseCore` |
| `HalcyonUI` | 库 | 设计系统：设计令牌、主题引擎、字体、基础组件、图表、动效、无障碍桥 | `HalcyonCore`、`HalcyonPlatform`、`Brand` |
| `HalcyonApp`（原 `SereinFan`） | 可执行，产品名 `Halcyon` | 应用外壳与各功能页面、菜单栏、系统集成 | 以上全部、`Sparkle` |
| `HalcyonHelper`（原 `SereinFanHelper`） | 可执行，root LaunchDaemon | 风扇写入、控制归属、读回监督、睡眠唤醒处理 | `HalcyonPlatform` |
| `HalcyonWidget`（原 `FanfoldWidget`） | 由脚本用 `swiftc` 编译的小组件扩展 | 读取 app group 摘要并显示 | 无 package 依赖，共享载荷源文件 |
| `Brand` | 库 | 标志几何与品牌色 | 无 |
| `LicenseCore` | 库 | 离线许可证编解码 | 无 |
| `IconRenderer`、`LicenseTool` | 维护者工具 | 生成图标、签发许可证 | `Brand`、`LicenseCore` |

依赖规则：

- 只能向左（下层）依赖，不得反向导入；不得形成循环。
- `HalcyonCore` 不导入 `SwiftUI`、`AppKit`；`HalcyonPlatform` 不导入 `HalcyonCore`。
- `HalcyonApp` 可越层直接使用 `HalcyonPlatform` 的快照类型，但写硬件只能经 `HalcyonCore` 的控制状态机。
- 跨 target 使用的声明标 `package`，不用 `public`（产品不对外提供库）。
- 新 target 只在出现第二个使用方或需要独立的信任边界时才拆，不为文件过大而拆。

## 3. Target 内目录

功能域与产品模块一一对应；同一域在不同 target 中用同一个目录名。

| 功能域目录 | HalcyonApp | HalcyonCore | HalcyonPlatform |
|---|---|---|---|
| `App/` | 入口、生命周期、主窗口、导航、模块服务环境、主题管理 | 模块注册、模块服务、设置 | — |
| `Features/Overview/` | 总览页、历史卡片 | 状态词、总览布局 | — |
| `Features/Performance/` | 性能页 | — | `Metrics/`：CPU 与系统指标采样 |
| `Features/Sensors/` | 传感器列表与详情 | 传感器提醒 | `Sensors/`：温度传感器目录 |
| `Features/Power/` | 电池与电源页 | — | `Power/`：电池读数 |
| `Features/FanControl/` | 风扇控制页、曲线编辑、自动规则、助手安装提示、高温辅助与恢复会话 | `FanControl/`：控制状态机、模式、档位、预设、曲线、规则；`ThermalControl/`：高温辅助策略和恢复记录 | `FanControl/`：风扇控制器；`Helper/`：XPC 协议、客户端、安装；`ThermalControl/`：进程优先级与内置屏亮度 |
| `Features/Sweep/` | 拂尘页面 | 扫描服务、选择授权、清理批次与撤销契约 | 文件系统扫描、分类、安全清理与撤销 |
| `Features/DailyTools/` | 日常工具页面 | `DailyTools/`：日常工具服务、时钟与倒计时格式 | `DailyTools/`：剪贴板、退出应用、保持唤醒、桌面项目偏好、键盘清洁等系统动作 |
| `Features/MenuBar/` | 菜单栏面板、状态项视图与绘制 | `MenuBar/`：状态项文本 | — |
| `Features/Settings/` | 设置页、外观、Pro 区块 | — | — |
| `Features/Onboarding/` | 引导、帮助 | — | — |
| `Integrations/` | `Hotkeys/`、`Intents/`、`Widget/`、`Updates/` | — | — |
| `Telemetry/` | — | 遥测历史、长期归档（`TelemetryArchive`）、CSV 导出 | — |
| `Licensing/` | — | 许可证访问与存储 | — |
| `Formatting/` | — | 显示格式化 | — |
| `SMC/` | — | — | SMC 连接、硬件快照、监测器、诊断 |

`HalcyonUI` 按设计系统层次分：`Foundation/`（令牌、主题引擎、字体）、`Components/`、`Charts/`、`Motion/`、`Accessibility/`、`Brand/`。

测试目录镜像源码：`Tests/HalcyonCoreTests/FanControl/PanelStateTests.swift` 对应 `Sources/HalcyonCore/FanControl/PanelState.swift`。

## 4. 命名

- 工程名 Halcyon，产品名「清晏 · Halcyon」，风扇模块的产品文案沿用「折扇」。代码标识不再用 `SereinFan`、`Fanfold`、`Mist` 前缀；只有指代旧产品遗留物的标识保留旧名（例如迁移旧设置域、识别旧助手 `com.serein.fanfold.helper`）。
- 文件以其主要类型命名，一个文件一个主要类型；超过约 500 行的视图文件按自然区块拆到同目录的 `<Feature><Part>.swift`。安全相关状态机（`PanelState`、`FanController`、助手）不为行数机械拆分。
- 视图 `<Name>View`，设置区块 `<Name>Section`，测试 `<Subject>Tests`。
- 本地化表：应用 `Localizable`、小组件 `Localizable`、意图 `HalcyonIntents`、快捷指令 `AppShortcuts`。

## 5. 不可变标识

下列值写入用户机器、钥匙串、系统服务或签名要求，改动会让已装助手、设置、许可证或快捷指令失效。改名只动源码层名字，不动这些值：

| 项 | 值 |
|---|---|
| 应用 / 小组件 / 助手 bundle ID | `com.serein.halcyon`、`com.serein.halcyon.widget`、`com.serein.halcyon.helper` |
| 助手安装路径 | `/Library/PrivilegedHelperTools/com.serein.halcyon.helper`、`/Library/LaunchDaemons/com.serein.halcyon.helper.plist` |
| XPC Mach 服务名与协议方法签名 | 见 `HalcyonPlatform/Helper/FanHelperProtocol.swift` |
| 签名 Team ID | `5NVURXBRZM` |
| 钥匙串服务、app group、设置键前缀、许可证前缀 | `com.serein.halcyon.license`、`<TEAMID>.com.serein.halcyon`、`halcyon.`、`HALCYON1-` |
| App Intent 类型名 | 现有意图结构体名（快捷指令按类型名引用） |

应用可执行文件名为 `Halcyon`（2026-11-29 由 `SereinFan` 改名）。已装助手在设置页显示「需要更新」，由用户在现场授权重装一次；Agent 不触发安装。

## 6. 质量门禁

| 检查 | 命令 | CI |
|---|---|---|
| 编译 | `swift build` | 是 |
| 单元测试 | `swift test`（不写硬件） | 是 |
| 本地化完整性 | `sh Scripts/check/check-localization.sh` | 是 |
| C++ 采样器测试 | `sh Scripts/check/run-csmc-tests.sh` | 是 |
| 打包校验 | `sh Scripts/build/build-app.sh`（CI 用 ad-hoc） | 是 |
| 实机与界面 | 按 `.omp/AGENTS.md` 的桌面规则取证 | 否，单元测试不能代替 |

`make check` 依次运行前四项。

## 7. 文档

| 路径 | 内容 |
|---|---|
| `docs/README.md` | 文档索引 |
| `docs/product/PRODUCT.md` | 产品构想、模块、路线图（已实现与待实现分开） |
| `docs/product/DESIGN.md` | 设计系统与视觉规范 |
| `docs/architecture/ARCHITECTURE.md` | 运行时架构与信任边界 |
| `docs/architecture/REPOSITORY.md` | 本文件 |
| `docs/architecture/decisions/NNNN-<主题>.md` | 架构决策记录：背景、决定、后果 |
| `docs/development/SAMPLING-PERFORMANCE.md` | 采样性能测量 |
| `docs/release/RELEASING.md` | 签名、公证、Sparkle、发布清单与版本策略 |

每个事实只有一个出处：安全边界以 `SECURITY.md` 为准，结构以本文件为准，其余文档链接过去而不复述。

## 8. 分支、提交与版本

- `main` 是唯一主干，始终可构建、测试全绿。
- `ui/library` 是设计系统的长期分支，定期与 `main` 双向同步。
- 其他工作用短期分支 `<类型>/<模块>-<主题>`，类型取 `feat`、`fix`、`refactor`、`docs`、`chore`、`test`、`perf`；经 PR 合入 `main` 后删除。不再保留按模块划分的长期分支。
- 提交信息用 Conventional Commits 前缀加中文摘要，例如 `refactor: 按功能域整理 HalcyonApp 目录`。
- 版本号 `MAJOR.MINOR.PATCH`，标签 `vX.Y.Z`；`CHANGELOG.md` 采用 Keep a Changelog 结构，`未发布` 只记尚未发布的改动。
- 发布、签名、公证与硬件写入需要单独授权，流程见 `docs/release/RELEASING.md`。
