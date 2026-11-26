# 架构与信任边界

折扇是 Swift Package 构建的原生 macOS 应用，提供带侧边栏的主窗口（概览、传感器、功耗与电池、风扇控制、设置）与菜单栏弹出面板，两者共用 `AppModel`（采样、遥测历史、设置）和 `PanelState`（控制状态机）。`Resources/Info.plist` 保留 `LSUIElement` 声明，GUI 启动后切换到普通应用模式并显示主窗口和 Dock 图标；关闭窗口不终止后台监测。入口 `Sources/SereinFan/Fanfold.swift` 根据参数进入 GUI、只读诊断或内部控制进程；直接运行未打包的可执行文件且无参数时会输出诊断。

官网版包含 Pro 离线许可证与 14 天试用、后台助手及 Sparkle 更新；App Store 版以 `APP_STORE` 在 Swift 和 C 两侧排除控制、助手、许可证及 Sparkle，沙盒内只做监测。两版共享本地监测、系统监测、菜单栏多项显示、小组件、快捷指令、双语界面和引导；小组件通过 app group 读取本地摘要。官网版自动规则和曲线在应用侧计算并经同一控制状态机发送目标。

- `Sources/SereinFan/`：应用生命周期、主窗口与菜单栏视图、遥测历史、传感器详情、收藏、提醒与 CSV 导出，以及设置、曲线计算和 `PanelState`。模式、预设和曲线持久化；旧版设置一次性迁移，高温通知开关需重新开启。
- `Sources/MistCore/`：只读硬件快照与诊断、XPC 协议、助手客户端、安装器及风扇控制器。电池和适配器数据来自可用的 `AppleSmartBattery` 属性，功耗仍分别读取 SMC `PSTR`、`PDTR`。不可用值以状态表达，不用零替代；系统热压力、温度和实测转速各有不同含义。
- `Sources/SereinFanHelper/`：root LaunchDaemon，以串行队列管理 XPC 连接、控制归属、定时检查及电源事件。仅接受符合安装时记录的应用代码签名要求的连接。
- `Sources/CSMC/`：SMC、IOHID 温度读取及特权安装所需的 C 桥接。相关接口不是稳定的公开硬件控制契约。
- `Sources/Brand/` 和 `Sources/IconRenderer/`：共享标志几何和图标生成工具；`swift run IconRenderer Resources/AppIcon.icns` 重新生成图标。
- `Tests/MistCoreTests/` 和 `Tests/SereinFanTests/`：解码、诊断、控制及面板状态测试；测试替身不能证明真实设备行为。
- `Scripts/build-app.sh` 和 `Resources/Info.plist`：脚本组装官网版 `.build/Fanfold.app` 或商店版 `.build/Fanfold-AppStore.app`。官网版签名依次选择显式身份、可用 Developer ID、本地自签名、ad-hoc；详见[签名说明](RELEASING.md#本地签名)。

普通监测和诊断为只读路径。首次选择非自动模式时，应用请求管理员授权，通过一次性特权安装进程注册常驻 LaunchDaemon；之后经 XPC 切换模式。助手安装至 `/Library/PrivilegedHelperTools/com.serein.fanfold.helper`，对应配置为 `/Library/LaunchDaemons/com.serein.fanfold.helper.plist`。卸载入口为「设置 › 后台助手」，手动卸载命令见 [README](../README.md)。助手状态检查比较已安装助手与随附助手的 designated requirement，并核对启动参数中的应用身份；同一证书签名的重建通常无需重装。ad-hoc 重建改变 cdhash 或更换证书时，需更新助手并再次授权。

官网版控制支持原生 Apple 芯片且检测到 1 至 4 台风扇的 Mac；`Mac17,9` 经实机验证，其他符合条件的机型为测试版，Intel 和无风扇机型仅监测。目标可在每台风扇的最低至最高范围内设定。曲线由应用在采样时根据所选温度计算固定目标，经节流后发送给助手；传感器持续 10 秒不可读时尝试交回系统。助手每秒监督读回，退出、控制连接断开或睡眠时尝试交回；唤醒后连接仍在时延迟 5 秒尝试恢复。热压力、温度、收敛、失速和外部改动的保护条件及其例外见 [安全边界](../SECURITY.md)。无法确认交回时拒绝新的固定转速请求，故障恢复仍受系统和硬件限制。
