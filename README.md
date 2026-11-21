# 听岚 · Mistwhisper

中文产品名「听岚」，英文产品名 **Mistwhisper**。`SereinFan` 是仓库、Swift package 和可执行文件的工程名。

听岚是独立原生 macOS 菜单栏应用。菜单栏显示温度和最高实测风扇转速；展开后可查看测温来源、逐风扇实际 RPM 与系统热压力。未读到数值不显示为 0；没有可用的 SMC 接口、读数不可用、确认无风扇和实测 0 RPM 是不同状态。

## 本地构建与运行

需要 macOS 13+ 与 Swift 6+。不依赖第三方应用或 helper。构建和普通监测无需管理员权限或开发者证书。

```sh
sh Scripts/build-app.sh
open .build/Mistwhisper.app
```

本机快速诊断用 `swift run SereinFan --diagnostics`；`swift run SereinFan --smc-diagnostics` 可在后台只读检查 `Mac17,9` 的风扇模式、目标值及 SMC 元数据，不打开窗口、不写入硬件。`swift test` 运行传感器解码和控制事务测试，不写入真实硬件。也可用 Xcode 打开 `Package.swift`。

## 监测与控制边界

- **监测**：Apple Silicon 的温度来自确切命名的 `PMU tdie` 传感器组，显示该组最高有效读数，不能解释为 CPU 核心温度。Intel 路径尝试读 `TC0P` 邻近传感器。实时 RPM 来自 SMC 的 `F#Ac`；Apple Silicon、Intel 的支持按实际传感器和数据类型判断。
- **系统自动**是默认状态。手动和命名预设使用固定 RPM，不是最低转速。输入、保存、选择预设不会改速，且不会在再次启动时自动应用。固定转速控制路径仅对原生 `arm64` 的 `Mac17,9` 且键、热读数及自动状态符合预检的主机开放；未把同一控制协议推广至其他机型。
- 实际应用要求先确认本次各风扇目标，再走 macOS 管理员授权。有风险时保留系统自动，不会启用固件测试模式、修改 sudoers、注册常驻服务或连接第三方 helper。临时授权使用已弃用的 `AuthorizationExecuteWithPrivileges`；当前设备上管理员启动、写入和实转速尚需逐项验证，不能从键存在推断可写。
- 单次固定转速最长 5 分钟，拒绝低于开始时自动实际值或目标值的转速。控制进程在热压力非正常、`PMU tdie` 达到软件自限温度或不可读、读回异常、睡眠、失去界面连接或结束时尝试交回系统并验证。强杀控制进程、系统/驱动卡死或拒绝写入时不能保证复位；若界面提示无法确认系统已接管，请重启 Mac，不要继续加负载。

AppleSMC 与 IOHID 温度事件均不是 Apple 对外稳定接口。ABI 和机型观察参考 [OpenCorePkg 1.0.7](https://github.com/acidanthera/OpenCorePkg/blob/1.0.7/Include/Apple/IndustryStandard/AppleSmc.h)（BSD-3-Clause）、[fanpro `c312596`](https://github.com/omar16100/fanpro/blob/c312596f8ab086bb8aadd7640b7a945911e61e1c/docs/smc_reference.md)（MIT）、[Onyx `102c870`](https://git.scarriffle.com/Scarriffle/onyx/raw/commit/102c87083534ec3c7bc45908c3fab5bb98f28de9/docs/spikes/A-smc.md)（仅引用公开的 Mac17,9 只读记录，未复制代码）。其余固定参考见 C 桥接源文件。
