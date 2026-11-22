# 听岚 · Mistwhisper

中文产品名「听岚」，英文产品名 **Mistwhisper**。`SereinFan` 是仓库、Swift package 和可执行文件的工程名。

听岚是独立原生 macOS 应用，提供普通主窗口与菜单栏弹出面板，保留同一套监测与控制设计。菜单栏显示温度和最高实测风扇转速；面板可查看测温来源、逐风扇实际 RPM 与系统热压力。未读到数值不显示为 0；没有可用的 SMC 接口、读数不可用、确认无风扇和实测 0 RPM 是不同状态。

## 本地构建与运行

需要 macOS 13+ 与 Swift 6+。不依赖第三方应用或 helper。构建和普通监测无需管理员权限或开发者证书。

```sh
sh Scripts/build-app.sh
open .build/Mistwhisper.app
```

本机快速诊断用 `swift run SereinFan --diagnostics`；`swift run SereinFan --smc-diagnostics` 可在后台只读检查 `Mac17,9` 的风扇模式、目标值及 SMC 元数据，不打开窗口、不写入硬件。`swift test` 运行传感器解码和控制事务测试，不写入真实硬件。也可用 Xcode 打开 `Package.swift`。

启动会显示可调整大小的主窗口和 Dock 图标；菜单栏仍保留原弹出面板，其中的「打开主窗口」可随时回到主窗口。关闭窗口不退出监测，再次点击 Dock 图标可重新打开；退出应用仍走原有的安全恢复流程。两个界面共用实时硬件状态和控制会话，不会各自启动控制进程。

## 监测与控制边界

- **监测**：Apple Silicon 的温度来自确切命名的 `PMU tdie` 传感器组，显示该组最高有效读数，不能解释为 CPU 核心温度。Intel 路径尝试读 `TC0P` 邻近传感器。实时 RPM 来自 SMC 的 `F#Ac`；Apple Silicon、Intel 的支持按实际传感器和数据类型判断。
- **系统自动**是默认状态。手动和命名预设使用固定 RPM，不是最低转速。输入、保存、选择预设不会改速，且不会在再次启动时自动应用。固定转速控制路径仅对原生 `arm64` 的 `Mac17,9` 且键、热读数及自动状态符合预检的主机开放；未把同一控制协议推广至其他机型。
- 实际应用要求先确认本次各风扇目标，再走 macOS 管理员授权。不启用固件测试模式、不修改 sudoers、不注册常驻服务、不连接第三方 helper。临时授权使用已弃用的 `AuthorizationExecuteWithPrivileges`。本机 `Mac17,9`（macOS 27.3）实测已启动授权控制进程，但风扇 1 的 `F0Tg` 回读未保持请求转速，事务中止并验证交回系统自动。此次未验证固定转速成功，也未测试风扇 2 的写入；现有控制入口仅供实验，不应依赖。
- 单次固定转速最长 5 分钟，拒绝低于开始时自动实际值或目标值的转速。控制进程在热压力非正常、`PMU tdie` 达到软件自限温度或不可读、读回异常、睡眠、失去界面连接或结束时尝试交回系统并验证。强杀控制进程、系统/驱动卡死或拒绝写入时不能保证复位；若界面提示无法确认系统已接管，请重启 Mac，不要继续加负载。

### 实机观察

一次用户手动设为 7826 RPM 并完成管理员授权的试验中，用户观察到明显加速；日志随后以“转速读数与硬件范围不一致”为由交回系统，事后确认两颗风扇均为自动模式。旧错误未包含原始实测/目标值，具体越界分支仍未知。实测 RPM 的上界检查现复用既有测量容差，写入目标仍受原硬件范围限制；此修补尚未实机验证。

随后一次 5000 RPM 会话中，用户报告实测稳定在 4997–5001 RPM，面板也显示已接管及剩余会话时间。结束控制后，只读检查确认两颗风扇均为系统自动模式。这是本机该目标下的改速与正常交接证据，不代表最高转速、其他机型或所有异常恢复路径均已通过验收。


### 预设与会话状态

展开「固定转速与预设」后，可将当前有效目标另存为命名预设；选择已有预设后，可原位改名或用当前目标更新，保留原预设身份。名称不能为空或与其他预设重复，目标须符合当前风扇及有效范围。选择、编辑和保存均不会改速；实际应用仍须单独确认和管理员授权。

固定转速确认生效后，面板显示本次会话的保守剩余时间，沿用当前会话期限，不从打开面板或收到授权时重新计时。倒计时归零不代表系统已接管；必须继续等待恢复确认，恢复失败时按面板提示处理。

### 系统自动与管理员授权

「使用系统自动转速」把本应用的固定转速会话交回 macOS，由系统根据温度和负载决定转速；不是将当前 RPM 保存为固定目标。面板继续显示逐风扇实际 RPM，只有确认自动状态后才显示正在使用系统自动，恢复失败或读数不可用不会冒充成功。

应用运行期间会复用系统已授予且仍认可的管理员授权，切回系统自动或结束一次控制会话不再主动销毁它。每次应用目标仍保留应用内确认、签名检查和系统权限重验；权限过期、被撤销或可执行文件身份改变时，系统仍可能要求再次授权。授权不写入磁盘，不保存密码，不改变五分钟控制上限。

当前版本不安装常驻特权服务，也不承诺退出应用或重启后仍免授权。只读监测及启动不申请控制权限；跨重启的免重复授权需要另行设计并正常批准持久特权组件，不能靠缓存密码或已有的 root 终端实现。


AppleSMC 与 IOHID 温度事件均不是 Apple 对外稳定接口。ABI 和机型观察参考 [OpenCorePkg 1.0.7](https://github.com/acidanthera/OpenCorePkg/blob/1.0.7/Include/Apple/IndustryStandard/AppleSmc.h)（BSD-3-Clause）、[fanpro `c312596`](https://github.com/omar16100/fanpro/blob/c312596f8ab086bb8aadd7640b7a945911e61e1c/docs/smc_reference.md)（MIT）、[Onyx `102c870`](https://git.scarriffle.com/Scarriffle/onyx/raw/commit/102c87083534ec3c7bc45908c3fab5bb98f28de9/docs/spikes/A-smc.md)（仅引用公开的 Mac17,9 只读记录，未复制代码）。其余固定参考见 C 桥接源文件。

另有 [AutoFansMac `d4d2ae6`](https://github.com/garyhooi/AutoFansMac/blob/d4d2ae6232e0837f577ed80b915ac230b9d16d65/Docs/COMPATIBILITY.md) 在 macOS 27.0 上的 Mac17,9 风扇响应报告，以及 [fan-control `a34c450`](https://github.com/adilkairolla/fan-control/blob/a34c450065fea6ba7a60cf4988637ff89cc99a1a/README.md) 在另一机型 Mac17,7 上关于 `F0Tg` 立即回读滞后的报告（均为 MIT 项目，仅引用公开观察，未复制代码）。两者不能证明本机 macOS 27.3 的写入结果。

## 工程文档

```text
Sources/
  SereinFan/          AppKit 菜单栏应用与界面状态
  MistCore/           硬件快照、诊断、控制策略和会话
  CSMC/               C / IOKit 桥接及公开头文件
Tests/                无硬件写入的 Swift Testing 测试
Resources/            app bundle 元数据
Scripts/              本地打包入口
docs/                 架构和发布说明
.github/              CI、依赖更新和协作模板
```

- [架构与信任边界](docs/ARCHITECTURE.md)
- [开发、测试与贡献](CONTRIBUTING.md)
- [安全边界与问题报告](SECURITY.md)
- [构建与发布](docs/RELEASING.md) · [变更记录](CHANGELOG.md)

本仓库目前没有选择开源许可证。自动化测试与本地打包不代表菜单栏交互或真实硬件控制已通过验收。

## 在 OMP 中规划产品

在仓库根目录运行 `omp`：新主会话默认用 OpenAI API Key，先进入 Plan，由主会话依据 `.omp/AGENTS.md` 中的最终产品目标编排里程碑。只有显式选择 `@daybreak` 才默认走 ChatGPT 账户。API Key 和登录凭证均不写入本仓库。

旧会话可能记住了不同的提供商。要保留原对话并按项目默认模型继续，先退出那个 OMP 进程，再在同一目录运行 `omp -c --model openai/gpt-6.2-sol:high`；若需重新规划，在主会话进入 `/plan`。项目不启用 OMP 的通用自动回退：缺 Key、临时限流和原因不明的 429 都不是余额耗尽的证据。

主会话收到明确的 API 硬配额错误时会提示同模型的会话级切换命令，例如 `/switch openai-codex/gpt-6.2-sol`。这是提示，不会自动重发失败任务或动用订阅。API 额度恢复后用 `/switch openai/gpt-6.2-sol` 切回。`/switch` 不改项目默认角色。
