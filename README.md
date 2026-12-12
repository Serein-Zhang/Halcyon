<p align="center">
  <img src="docs/assets/halcyon-icon.png" width="128" height="128" alt="清晏 · Halcyon 应用图标">
</p>

<h1 align="center">清晏 · Halcyon</h1>

<p align="center">在 macOS 菜单栏查看温度、负载和功耗，找出占用磁盘空间的文件，也可在支持的 Apple 芯片 Mac 上调节风扇。</p>

<p align="center"><em>A native menu bar toolbox for macOS: system monitoring, fan control on Apple silicon, and disk space cleanup. UI in Simplified Chinese and English.</em></p>

> **项目状态：开发中。** 已提供签名、公证的测试版安装包，尚无正式版；所有功能免费，项目以 MIT 许可证开源，见[开源与许可证](#开源与许可证)。

| 使用前须知 | 说明 |
|---|---|
| **用途** | 系统监测（CPU、内存、GPU、磁盘、网络、温度、风扇、电池与功耗）、风扇控制、磁盘占用查看与清理 |
| **系统** | macOS 13 或更高版本 |
| **硬件** | 监测：Apple 芯片与 Intel Mac。风扇控制：原生运行的 Apple 芯片 Mac 且检测到 1–4 台风扇；`Mac17,9` 已实机验证，其他符合条件的机型为测试版。没有风扇的 Mac 也可使用「高温辅助」；调暗需要支持的内置屏 |
| **语言** | 简体中文、English，跟随 macOS 的应用语言设置 |
| **获取** | [下载 beta0.3.1 DMG](https://github.com/Serein-Zhang/Halcyon/releases/tag/beta0.3.1-build5)（需有仓库访问权限）或[从源码构建](#从源码构建) |
| **费用** | 所有功能均免费使用 |

## 当前功能

主窗口侧栏固定显示**概览**、**设置**和**帮助**，宽度可拖动调整并记忆；其余模块可在「设置 › 模块」中开关，关闭后对应页面隐藏。

| 模块 | 已实现 |
|---|---|
| 概览 | 关键读数和状态汇总 |
| 性能 | 系统与逐核 CPU、内存压力、GPU、磁盘、网络、平均负载及历史图表 |
| 散热 | 可读温度传感器（HID 与 SMC）、风扇转速、单个传感器详情与历史、收藏、温度提醒和 CSV 导出；主温度来源和图表时间范围可选，可在本机保存汇总历史（默认关闭）。概览趋势卡的「导出历史」与散热页「导出 CSV › 历史样本…」可按「全部可用 / 最近一小时 / 最近一天 / 仅归档」导出：内存中的实时采样逐条写出，长期归档为平均值（近约 24 小时每分钟一条，更早每小时一条） |
| 电源 | 电源页面重做；电池电量、容量、健康度、循环次数、电压电流与适配器信息，SMC 整机与适配器功耗曲线 |
| 折扇（风扇控制） | 系统自动（默认）、固定转速、均衡／强劲／全速档位、命名预设、温度曲线与自动规则；用本机已有历史生成曲线建议，可预览后保存（不会自动应用）；本机校准须主动开始 |
| 拂尘（磁盘清理） | 在主窗口侧栏打开「拂尘」（若未显示，可在「设置 › 模块」开启），再用页面中的「拂尘工作区」分段控件切换四个工作区：「缓存与残留」查看已知位置的缓存与残留，默认只勾选可放心清理的项目；「磁盘图谱」扫描启动卷或所选文件夹，用方格图逐层查看，按应用与类别浏览；「副本比对」按内容比对、推荐保留一份，可能共享存储，移除不保证释放空间；「应用负载」确认后只请求所选应用正常退出、不强制结束，并核对退出结果。有筛选时只处理当前筛选结果里已勾选的项目，超过单次上限分批处理。清理默认移入废纸篓并可撤销；「直接删除」每次单独确认且不可撤销；系统保护项只读展示 |
| 日常工具 | 保持唤醒、通过系统设置临时隐藏桌面图标、可调时长的键盘清洁；屏幕取色、剪贴板转纯文本、图片识字、清空和撤销；经确认后请求应用正常退出或推出外置磁盘 |
| 扩展 | 侧栏「扩展」页运行用户编写的程序并呈现读数、列表和动作；「设置 › 模块」中的「扩展」开关控制整个模块，每张卡片可单独切换「在菜单栏面板显示」；可按状态筛选或搜索，同时最多运行 4 个，其余排队并显示「排队中」。扩展以普通用户权限运行，不是沙盒，启用前应检查代码；见[扩展制作指南](docs/development/EXTENSIONS.md)。 |

没有风扇的 Mac 也可在「折扇」使用**高温辅助**（默认关闭）。达到设定温度时，可将所选应用调为后台优先级，也可调暗支持的内置屏，两项可单独开启。关闭辅助或温度回落时，清晏会尝试恢复；高温辅助不控制风扇，也不需要风扇后台助手。限制见[安全说明](SECURITY.md#高温辅助)。

另有菜单栏状态显示（可选多项读数）与弹出面板、桌面小组件、快捷指令、全局快捷键（默认未绑定）、风扇异常提醒、首次启动引导和帮助页。隐藏或最小化不会停止监测；关闭主窗口或按 ⌘Q 会收起到菜单栏。测试版自构建 4 起支持 Sparkle beta 自动更新；构建 2 和 3 需先手动安装新版。

完全磁盘访问（扩大拂尘可读范围）、辅助功能和输入监控均为可选权限。首次引导的「可选权限」和「设置 › 权限」会说明用途并显示状态，不自动请求。按需点「打开系统设置」，由你决定是否允许。键盘清洁需要辅助功能与输入监控，「锁定屏幕」只需要辅助功能。通知权限只在开启提醒时请求。

读不到的数值显示为不可用，不会显示为 0；「没有可用的 SMC 接口」「读数不可用」「确认无风扇」和「实测 0 RPM」是不同状态。

## 路线图

未完成能力与模块分期详见[产品说明与路线图](docs/product/PRODUCT.md#待实现与路线图)。
路线图只列尚未实现的产品能力，不影响现有功能的免费使用。

## 从源码构建

需要 macOS 13+ 与 Swift 6 工具链。打包应用（`make app`）还会编译小组件与快捷指令元数据，需要安装完整的 Xcode（CI 使用 Xcode 27.2）。唯一的外部 Swift 包依赖是固定版本的 [Sparkle 2.10.1](https://github.com/sparkle-project/Sparkle)，由 SwiftPM 自动获取。

```sh
git clone https://github.com/Serein-Zhang/Halcyon.git
cd Halcyon
make build   # swift build
make test    # swift test
make check   # 编译、测试、本地化覆盖检查与 C++ 采样器测试
make app     # 打包为 .build/Halcyon.app
open .build/Halcyon.app
```

构建、测试和普通监测都不需要管理员权限或开发者证书。打包脚本优先使用 Developer ID Application 签名身份，找不到时依次尝试可选的本地自签名身份和 ad-hoc 签名；选择规则和风险见[本地签名](docs/release/RELEASING.md#本地签名)。ad-hoc 重新构建会改变代码签名，已安装的后台助手需要在设置中更新并再次授权。

只读诊断：`swift run Halcyon --diagnostics` 输出本机读数概况，`swift run Halcyon --smc-diagnostics` 检查风扇模式、目标值与 SMC 元数据。两者不打开窗口、不写入硬件。也可以用 Xcode 打开 `Package.swift` 开发。

手动启动会显示主窗口和 Dock 图标；作为登录项启动时，「设置 › 通用 › 启动」中的「登录时仅显示菜单栏」（默认打开）让清晏只在菜单栏运行。关闭主窗口（红色关闭按钮或 ⌘W）或按 ⌘Q 都只会收起到菜单栏，不会完全退出；菜单栏照常监测。可从菜单栏面板点「显示主窗口」、再次打开应用，或在设置里绑定「显示主窗口」全局快捷键，回到上次页面。要完全退出，请选择「退出清晏」；应用会先尝试把风扇交回系统。

## 风扇控制与安全

风扇控制默认关闭（系统自动）。首次切换到非自动模式时，清晏会请你输入一次管理员密码，安装随应用提供的后台助手；之后切换模式不再要求密码。助手只接受风扇控制相关的固定协议，并通过 XPC 校验应用的代码身份。其余模块都以普通权限运行。

退出应用、控制连接断开或睡眠时，助手会尝试把风扇交回系统。过热、转速异常或外部软件反复改动风扇也可触发交回；所有风扇目标均达到各自最高转速的 95% 时，温度和热压力两项不触发交回。软件不能保证硬件恢复；如果提示无法确认系统已接管，请重启 Mac，不要继续增加负载。完整条件见 [SECURITY.md](SECURITY.md)。

可在「设置 › 后台助手」卸载助手，卸载前会先交回系统自动。需要手动卸载时，先退出清晏，再在终端运行：

```sh
sudo launchctl bootout system/com.serein.halcyon.helper
sudo rm -f /Library/LaunchDaemons/com.serein.halcyon.helper.plist /Library/PrivilegedHelperTools/com.serein.halcyon.helper
```

本项目由「折扇 · Fanfold」迁移而来。清晏使用新的应用标识，也不使用折扇时期的旧助手。

## 隐私

清晏不收集或上传用户资料或硬件读数，不含广告或使用分析。有更新源的版本可用 Sparkle 自动检查，并由用户选择是否自动下载；未配置更新源的源码构建不会检查更新。联网范围见 [PRIVACY.md](PRIVACY.md)。

## 文档

- [文档索引](docs/README.md)
- [产品说明与路线图](docs/product/PRODUCT.md) · [设计系统](docs/product/DESIGN.md)
- [运行时架构](docs/architecture/ARCHITECTURE.md) · [仓库结构与工程约定](docs/architecture/REPOSITORY.md)
- [构建与发布](docs/release/RELEASING.md) · [变更记录](CHANGELOG.md)
- [第三方声明](THIRD_PARTY_NOTICES.md)

## 参与贡献

欢迎通过 [Issues](https://github.com/Serein-Zhang/Halcyon/issues) 报告问题或提出建议，请使用仓库提供的模板，不要粘贴密码、令牌或完整的个人诊断数据。提交代码前请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

涉及硬件的改动，请写明机型、系统版本和实际观察；单元测试不能代替真实风扇的写入与恢复验证。

## 安全问题

请不要在公开 issue 或 pull request 中披露可利用漏洞。报告方式和硬件安全边界见 [SECURITY.md](SECURITY.md)。

## 开源与许可证

清晏以 MIT 许可证开源（见根目录 [LICENSE](LICENSE)），所有功能均免费使用。随应用分发的第三方依赖与组件见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。在应用中可从「设置 › 关于 › 开源许可」点「查看许可…」离线查看这些文件。

## 参考与致谢

AppleSMC 与 IOHID 温度事件都不是 Apple 公开的稳定接口。以下项目仅作为键名、ABI 或公开观察的参考，未复制其代码：

- [OpenCorePkg 1.0.7](https://github.com/acidanthera/OpenCorePkg/blob/1.0.7/Include/Apple/IndustryStandard/AppleSmc.h)（BSD-3-Clause）：SMC ABI
- [exelban/stats `fc3033a`](https://github.com/exelban/stats/blob/fc3033afe6ea9e746048c7d903c325db78772136/Modules/Sensors/values.swift)（MIT）：功耗键 `PSTR`、`PDTR` 的含义
- [fanpro `c312596`](https://github.com/omar16100/fanpro/blob/c312596f8ab086bb8aadd7640b7a945911e61e1c/docs/smc_reference.md)（MIT）：SMC 参考
- [Onyx `102c870`](https://git.scarriffle.com/Scarriffle/onyx/raw/commit/102c87083534ec3c7bc45908c3fab5bb98f28de9/docs/spikes/A-smc.md)：公开的 `Mac17,9` 只读记录
- [AutoFansMac `d4d2ae6`](https://github.com/garyhooi/AutoFansMac/blob/d4d2ae6232e0837f577ed80b915ac230b9d16d65/Docs/COMPATIBILITY.md)（MIT）、[fan-control `a34c450`](https://github.com/adilkairolla/fan-control/blob/a34c450065fea6ba7a60cf4988637ff89cc99a1a/README.md)（MIT）：`Mac17,9`、`Mac17,7` 的风扇响应观察

其余固定参考见 C 桥接源文件。
