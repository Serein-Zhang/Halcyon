# 架构与信任边界

清晏是 Swift Package 构建的原生 macOS 应用，提供带侧边栏的主窗口（总览｜监测：性能、传感器、电池与电源｜工具：风扇控制、空间透镜、日常工具｜设置、帮助，模块可在设置中关闭）与菜单栏弹出面板，两者共用 `AppModel`（采样、遥测历史、设置、模块开关）和 `PanelState`（控制状态机）。`Resources/Info.plist` 保留 `LSUIElement` 声明，GUI 启动后切换到普通应用模式并显示主窗口和 Dock 图标；关闭窗口不终止后台监测。入口 `Sources/SereinFan/Fanfold.swift` 根据参数进入 GUI、只读诊断或内部控制进程；直接运行未打包的可执行文件且无参数时会输出诊断。

清晏包含 Pro 离线许可证与 14 天试用、后台助手及 Sparkle 更新，并提供本地监测、系统监测、菜单栏多项显示、小组件、快捷指令、双语界面和引导；小组件通过 app group 读取本地摘要。自动规则和曲线在应用侧计算并经同一控制状态机发送目标。

- `Sources/SereinFan/`：应用外壳和各模块页面：生命周期、`AppModel`、主窗口与菜单栏视图、传感器详情、状态项绘制、热键、更新、小组件桥接与快捷指令。
- `Sources/HalcyonCore/`：不依赖界面框架的应用逻辑：`PanelState`、模式与档位、固定转速预设、曲线与自动规则、设置与收藏、提醒、状态项文本、遥测历史与 CSV 导出、许可证访问。模式、预设和曲线持久化。
- `Sources/HalcyonUI/`：共享的 SwiftUI 与 AppKit 组件、主题、动效、滚动读数和历史图表。依赖方向固定为 `MistCore` ← `HalcyonCore` ← `HalcyonUI` ← `SereinFan`，跨 target 使用的声明标 `package`。
- `Sources/MistCore/`：只读硬件快照与诊断、XPC 协议、助手客户端、安装器及风扇控制器。电池和适配器数据来自可用的 `AppleSmartBattery` 属性，功耗仍分别读取 SMC `PSTR`、`PDTR`。不可用值以状态表达，不用零替代；系统热压力、温度和实测转速各有不同含义。
- `Sources/SereinFanHelper/`：root LaunchDaemon，以串行队列管理 XPC 连接、控制归属、定时检查及电源事件。仅接受符合安装时记录的应用代码签名要求的连接。
- `Sources/CSMC/`：SMC、IOHID 温度读取及特权安装所需的 C 桥接。风扇和功耗的只读快照经 C++ 采样器：按连接缓存 SMC 键的类型和长度，每轮读取实时值。助手的读写不走这条缓存路径。相关接口不是稳定的硬件契约；测量见[采样性能记录](SAMPLING-PERFORMANCE.md)。
- `Sources/Brand/` 和 `Sources/IconRenderer/`：共享标志几何和图标生成工具；`swift run IconRenderer Resources/AppIcon.icns` 重新生成图标。
- `Tests/MistCoreTests/`、`Tests/HalcyonCoreTests/`、`Tests/HalcyonUITests/` 和 `Tests/SereinFanTests/`：按 target 分目录的解码、诊断、控制、面板状态、界面组件及应用模型测试；测试替身不能证明真实设备行为。
- `Scripts/build-app.sh` 和 `Resources/Info.plist`：脚本组装 `.build/Halcyon.app`。签名依次选择显式身份、可用 Developer ID、本地自签名、ad-hoc；详见[签名说明](RELEASING.md#本地签名)。

普通监测和诊断为只读路径。首次选择非自动模式时，应用请求管理员授权，通过一次性特权安装进程注册常驻 LaunchDaemon；之后经 XPC 切换模式。助手安装至 `/Library/PrivilegedHelperTools/com.serein.halcyon.helper`，对应配置为 `/Library/LaunchDaemons/com.serein.halcyon.helper.plist`。卸载入口为「设置 › 后台助手」，手动卸载命令见 [README](../README.md)。助手状态检查比较已安装助手与随附助手的 designated requirement，并核对启动参数中的应用身份；同一证书签名的重建通常无需重装。ad-hoc 重建改变 cdhash 或更换证书时，需更新助手并再次授权。

控制支持原生 Apple 芯片且检测到 1 至 4 台风扇的 Mac；`Mac17,9` 经实机验证，其他符合条件的机型为测试版，Intel 和无风扇机型仅监测。目标可在每台风扇的最低至最高范围内设定。曲线由应用在采样时根据所选温度计算固定目标，经节流后发送给助手；传感器持续 10 秒不可读时尝试交回系统。助手每秒监督读回，退出、控制连接断开或睡眠时尝试交回；唤醒后连接仍在时延迟 5 秒尝试恢复。热压力、温度、收敛、失速和外部改动的保护条件及其例外见 [安全边界](../SECURITY.md)。无法确认交回时拒绝新的固定转速请求，故障恢复仍受系统和硬件限制。
