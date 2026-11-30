# 清晏 · Halcyon

清晏是常驻菜单栏的 Mac 工具箱，产品构想见 [docs/product/PRODUCT.md](docs/product/PRODUCT.md)。本仓库由「折扇 · Fanfold」（SereinFan，已归档）迁移而来；当前功能仍是折扇的功能集，风扇控制模块沿用「折扇」之名。`Halcyon` 是仓库与 Swift package 名，应用 target 为 `HalcyonApp`，可执行文件名为 `Halcyon`。

主窗口按**概览**、**性能**、**散热**、**电源**和**折扇**组织；设置与帮助固定在侧栏底部，未实现模块不会显示。菜单栏提供紧凑视图与快捷档位。未读到数值不显示为 0；没有可用的 SMC 接口、读数不可用、确认无风扇和实测 0 RPM 是不同状态。

清晏仅通过官网和 GitHub 直接分发，提供免费监测，以及需要 Pro 的风扇控制、曲线和自动规则；首次尝试控制时开始 14 天试用，许可证在本机离线验证。应用内「购买」目前只打开网站，尚未接入收款。

应用还提供系统监测、可配置的菜单栏多项显示、全局快捷键、小组件、快捷指令、首次启动引导和帮助页；界面支持简体中文与英语。数据处理详见[隐私说明](PRIVACY.md)。

## 本地构建与运行

需要 macOS 13+ 与 Swift 6+，不依赖第三方应用或 helper。构建和普通监测无需管理员权限或开发者证书；风扇控制需要安装随应用提供的后台助手。
应用可执行文件改名后，已安装的后台助手会在设置中显示「需要更新」；需由用户在现场授权更新一次，Agent 不得触发此操作。

```sh
make build
make test
make check
make app
open .build/Halcyon.app
```

`make build` 等价于 `swift build`，`make test` 等价于 `swift test`，`make app` 等价于 `sh Scripts/build/build-app.sh`。`make check` 依次运行编译、测试、本地化和 C++ 采样器检查；也可分别运行 `swift build`、`swift test`、`sh Scripts/check/check-localization.sh` 与 `sh Scripts/check/run-csmc-tests.sh`。

构建脚本产出 `.build/Halcyon.app`。重新生成应用图标可运行：

```sh
swift run IconRenderer Resources/App/AppIcon.icns
```

本机快速诊断用 `swift run Halcyon --diagnostics`；`swift run Halcyon --smc-diagnostics` 可在后台只读检查 `Mac17,9` 的风扇模式、目标值及 SMC 元数据，不打开窗口、不写入硬件。也可用 Xcode 打开 `Package.swift`。

应用、小组件和快捷指令支持简体中文与英语，跟随 macOS 的应用语言设置；简体中文是开发语言。构建前可运行 `sh Scripts/check/check-localization.sh` 检查英文翻译覆盖。

启动会显示主窗口和 Dock 图标；菜单栏弹出面板中的「打开主窗口」可随时返回。关闭窗口不退出监测；退出应用时会尝试将风扇交回系统。两个界面共用硬件状态和控制连接。

## 监测与控制边界

- **监测**：Apple Silicon 的主温度来自确切命名的 `PMU tdie` 传感器组，显示该组最高有效读数，不能解释为 CPU 核心温度。Intel 路径尝试读 `TC0P` 邻近传感器。实时 RPM 来自 SMC 的 `F#Ac`，系统当前追随的目标来自 `F#Tg`；Apple Silicon、Intel 的支持按实际传感器和数据类型判断。
- **扩展遥测**：传感器列表包含全部读数有效的 IOHID 温度服务（芯片 die、固态硬盘 NAND、电池等，按产品名合并）；SMC 原始 `T***` 温度键只在查看时读取，没有可核实公开来源的键按原始键名显示，不推测含义。功耗读取 SMC `PSTR`（整机）与 `PDTR`（适配器输入），语义参考 [exelban/stats `fc3033a`](https://github.com/exelban/stats/blob/fc3033afe6ea9e746048c7d903c325db78772136/Modules/Sensors/values.swift)（MIT，仅引用键名含义）。CPU 占用为两次采样间的处理器节拍差。所有新增读取都是只读命令。
- **电池与适配器**：只读采集 `AppleSmartBattery` 可用属性，展示电量、满充与设计容量、健康度、循环次数、充电状态、电压、电流、功率、剩余时间及适配器信息；功耗与电池页还展示历史曲线。电池电流和功率为带符号读数，负值表示放电；设备未提供的字段显示不可用。
- **传感器与提醒**：可查看单个传感器详情和历史、收藏、选择菜单栏传感器，并为单个传感器设置温度提醒；也可启用风扇异常提醒。传感器页可导出当前读数或历史样本 CSV，提醒不改变风扇行为。为保持现有脚本兼容，CSV 列名不随应用语言变化（保留现有中文列名）；传感器名称和分组随界面语言显示，原始 ID 和来源保持不变。
- **系统自动**是默认状态。固定转速可在每台风扇的最低到最高范围内设定，包括低于当前转速的值；均衡、强劲、全速和预设也使用固定目标。原生运行的 Apple 芯片 Mac 且检测到 1 至 4 台风扇时开放控制：`Mac17,9` 已经实机验证，其他符合条件的机型为测试版；Intel 和无风扇机型仅提供监测。退出后再次启动时，若助手可用且风扇数据已读到，应用会尝试恢复上次选择的模式。
- **风扇曲线**：可选温度传感器并编辑温度与转速比例的曲线。应用采样后计算目标，仅在满足变化和节流条件时向助手发送固定目标；曲线仅在应用运行时执行。传感器连续 10 秒读不到时尝试交回系统自动；其他助手保护仍然适用。
- 首次切换到非自动模式时，按安装面板提示输入一次管理员密码，安装常驻 root 后台助手；之后切换模式不再要求密码。助手经 XPC 校验应用身份，并在控制期间每秒检查状态。可在「设置 › 后台助手」卸载；卸载会先尝试交回系统自动。
- 安装的文件为 `/Library/PrivilegedHelperTools/com.serein.halcyon.helper` 和 `/Library/LaunchDaemons/com.serein.halcyon.helper.plist`。如需手动卸载，请先退出应用，再在终端运行：

  ```sh
  sudo launchctl bootout system/com.serein.halcyon.helper
  sudo rm -f /Library/LaunchDaemons/com.serein.halcyon.helper.plist /Library/PrivilegedHelperTools/com.serein.halcyon.helper
  ```

- 本机如果还装着折扇时期的旧助手 `com.serein.fanfold.helper`，清晏不会使用它；可用同样的命令（把 `halcyon` 换成 `fanfold`）手动移除。

- 本地构建优先使用显式指定的签名身份，否则默认查找 Developer ID Application 身份；未找到时才尝试可选的本地自签名身份，最后回退至 ad-hoc。ad-hoc 重建可能改变 cdhash，需更新助手并再次输入管理员密码。签名选择、限制和安全风险见[发布说明](docs/release/RELEASING.md#本地签名)。
- 退出应用、控制连接断开或睡眠时会尝试交回系统；唤醒后若控制连接仍在，助手会在 5 秒后尝试恢复目标。控制期间若系统热压力为 serious、critical 或 unknown，或芯片温度连续 5 秒达到 95 °C，助手会尝试交回；所有目标均不低于各自最高转速的 95% 时，这两项热保护不触发交回。温度无法从 HID 读取时，不以零代替，热保护仅依赖系统热压力。
- 超过 20 秒未达到目标容差、持续失速、风扇状态连续读取失败，或系统／其他软件改动风扇后一分钟内再次改动时，助手也会尝试交回。第一次发现改动会重新设定一次。强制终止助手、系统或驱动卡死、写入被拒绝等情况不能保证复位；如提示无法确认系统已接管，请重启 Mac，不要继续增加负载。软件保护不应替代系统散热保护。

### 预设与设置迁移

自定义目标可保存为命名预设，预设可重命名、更新或删除。清晏使用新的应用标识，不读取折扇（`com.serein.fanfold`）和听岚（`com.serein.mistwhisper`）的设置、预设、试用记录及许可证，首次启动按全新安装处理；通知权限需要重新授予。

可用 `open -g .build/Halcyon.app --args --background` 后台打开主窗口；正常启动或主动选择「显示主窗口」仍会切到前台。


AppleSMC 与 IOHID 温度事件均不是 Apple 对外稳定接口。ABI 和机型观察参考 [OpenCorePkg 1.0.7](https://github.com/acidanthera/OpenCorePkg/blob/1.0.7/Include/Apple/IndustryStandard/AppleSmc.h)（BSD-3-Clause）、[fanpro `c312596`](https://github.com/omar16100/fanpro/blob/c312596f8ab086bb8aadd7640b7a945911e61e1c/docs/smc_reference.md)（MIT）、[Onyx `102c870`](https://git.scarriffle.com/Scarriffle/onyx/raw/commit/102c87083534ec3c7bc45908c3fab5bb98f28de9/docs/spikes/A-smc.md)（仅引用公开的 Mac17,9 只读记录，未复制代码）。其余固定参考见 C 桥接源文件。

另有 [AutoFansMac `d4d2ae6`](https://github.com/garyhooi/AutoFansMac/blob/d4d2ae6232e0837f577ed80b915ac230b9d16d65/Docs/COMPATIBILITY.md) 在 macOS 27.0 上的 Mac17,9 风扇响应报告，以及 [fan-control `a34c450`](https://github.com/adilkairolla/fan-control/blob/a34c450065fea6ba7a60cf4988637ff89cc99a1a/README.md) 在另一机型 Mac17,7 上关于 `F0Tg` 立即回读滞后的报告（均为 MIT 项目，仅引用公开观察，未复制代码）。两者不能证明本机 macOS 27.3 的写入结果。

## 仓库结构

仓库按 SwiftPM target 和功能域组织。完整目录布局、target 职责、依赖方向与工程约定见[仓库结构与工程约定](docs/architecture/REPOSITORY.md)，可视化概览见 [XMind 仓库逻辑导图](https://app.xmind.com/share/JOI1sE8Q)。

- [产品构想与路线图](docs/product/PRODUCT.md) · [设计系统](docs/product/DESIGN.md)
- [架构与信任边界](docs/architecture/ARCHITECTURE.md)
- [开发、测试与贡献](CONTRIBUTING.md) · [安全边界与问题报告](SECURITY.md)
- [采样性能](docs/development/SAMPLING-PERFORMANCE.md) · [构建与发布](docs/release/RELEASING.md) · [变更记录](CHANGELOG.md)

本仓库目前没有选择开源许可证。自动化测试与本地打包不代表菜单栏交互或真实硬件控制已通过验收。

## 在 OMP 中开发

在仓库根目录运行 `omp`。项目规则在 `.omp/AGENTS.md` 与 `.omp/RULES.md`，产品构想与路线图在 `docs/product/PRODUCT.md`；模型与路由跟随全局 OMP 配置，本项目不另设。
