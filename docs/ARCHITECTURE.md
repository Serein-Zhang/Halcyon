# 架构与信任边界

听岚是 Swift Package 构建的原生 macOS 应用，提供普通主窗口与菜单栏弹出面板，复用同一个 `MonitorPanel` 和 `PanelState`。`Resources/Info.plist` 保留 `LSUIElement` 声明，GUI 启动后切换到普通应用模式并显示主窗口和 Dock 图标；关闭窗口不终止后台监测。入口 `Sources/SereinFan/Mistwhisper.swift` 根据参数进入 GUI、只读诊断或内部控制进程；直接运行未打包的可执行文件且无参数时会输出诊断。

- `Sources/SereinFan/`：AppKit 应用生命周期、菜单栏面板和面板状态。用户在这里选择目标、确认请求和查看状态。
- `Sources/MistCore/`：硬件快照、SMC 连接与解码、诊断、风扇事务，以及界面与短生命周期控制进程间的会话。不可用值以状态表达，不用零替代；系统热压力、温度和实测转速各有不同含义。
- `Sources/CSMC/`：SMC、IOHID 温度读取和控制会话所需的 C 桥接。依赖 IOKit、CoreFoundation 和 Security 系统框架；相关接口不是稳定的公开硬件控制契约。
- `Tests/MistCoreTests/` 和 `Tests/SereinFanTests/`：解码、诊断、事务及面板状态的自动化测试。测试替身不能证明真实设备行为。
- `Scripts/build-app.sh` 和 `Resources/Info.plist`：从 Swift 可执行文件组装本地 app bundle 并进行 ad-hoc 签名。

普通监测和诊断为只读路径。实验性控制是另一条路径：预检和用户确认之后，应用请求管理员授权，启动短生命周期控制进程并通过会话通信；控制事务检查读回和恢复。手动/预设均为固定 RPM，最长五分钟。其故障恢复有物理与系统限制，详见 [安全边界](../SECURITY.md)。`--fan-worker` 是内部协议入口，不是供用户手工运行的命令。

实机历史测试中 `Mac17,9` 的一次写入未保持请求目标，事务中止并验证交回自动；这不证明固定转速可用，也不代表所有故障都能恢复。架构或测试改变后，需要分别验证只读行为、授权流程、硬件效果和恢复，不能用任何一项替代另一项。
